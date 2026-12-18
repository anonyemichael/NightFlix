import { createClient } from "npm:@supabase/supabase-js@2.120.1";

const json = (body: unknown, status = 200) =>
  Response.json(body, { status, headers: { "Cache-Control": "no-store" } });

function readKeyMap(name: string): Record<string, string> {
  const raw = Deno.env.get(name);
  if (!raw) return {};
  try { return JSON.parse(raw) as Record<string, string>; } catch { return {}; }
}

function getClients(accessToken: string) {
  const url = Deno.env.get("SUPABASE_URL");
  const publishable = readKeyMap("SUPABASE_PUBLISHABLE_KEYS").default ??
    Deno.env.get("SUPABASE_ANON_KEY");
  const secret = readKeyMap("SUPABASE_SECRET_KEYS").default ??
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !publishable || !secret) throw new Error("Supabase function credentials are not configured.");
  const userClient = createClient(url, publishable, {
    global: { headers: { Authorization: `Bearer ${accessToken}` } },
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const admin = createClient(url, secret, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  return { userClient, admin };
}

function seedboxConfig(): { base: URL; token: string } | null {
  const raw = Deno.env.get("CLOUD_SEEDBOX_URL");
  const token = Deno.env.get("CLOUD_SEEDBOX_SHARED_SECRET");
  if (!raw || !token) return null;
  try {
    const base = new URL(raw);
    if (base.protocol !== "https:" || base.username || base.password) return null;
    return { base, token };
  } catch { return null; }
}

async function fingerprint(value: string): Promise<string> {
  const bytes = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function infoHash(magnet: string): string | null {
  const match = /btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})/i.exec(magnet);
  return match?.[1]?.toLowerCase() ?? null;
}

function safeJob(row: Record<string, unknown>) {
  return {
    id: row.id,
    client_request_id: row.client_request_id,
    display_title: row.display_title,
    provider: row.provider,
    status: row.status,
    progress: row.progress,
    completed_bytes: row.completed_bytes,
    total_bytes: row.total_bytes,
    remote_job_id: row.remote_job_id,
    error_code: row.error_code,
    error_message: row.error_message,
    created_at: row.created_at,
    updated_at: row.updated_at,
    last_polled_at: row.last_polled_at,
  };
}

async function upstream(
  path: string,
  method: "GET" | "POST",
  body?: unknown,
): Promise<Record<string, unknown>> {
  const config = seedboxConfig();
  if (!config) throw new Error("Seedbox endpoint or shared secret is not configured.");
  const url = new URL(path, config.base);
  if (url.origin !== config.base.origin) throw new Error("Invalid Seedbox route.");
  const response = await fetch(url, {
    method,
    headers: {
      "Accept": "application/json",
      "User-Agent": "NightFlix-Supabase-Edge/1.0",
      "X-NightFlix-Token": config.token,
      ...(body ? { "Content-Type": "application/json" } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error(`Seedbox returned HTTP ${response.status}.`);
  const data = await response.json();
  if (!data || typeof data !== "object" || Array.isArray(data)) {
    throw new Error("Seedbox returned an invalid response.");
  }
  return data as Record<string, unknown>;
}

function mapStatus(status: unknown): string {
  switch (String(status ?? "").toLowerCase()) {
    case "ready": return "completed";
    case "downloading":
    case "buffering":
    case "queued":
    case "preparing": return "running";
    case "failed":
    case "error": return "failed";
    case "cancelled":
    case "canceled": return "cancelled";
    default: return "queued";
  }
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204 });
  const authHeader = req.headers.get("Authorization") ?? "";
  const accessToken = authHeader.replace(/^Bearer\\s+/i, "");
  if (!accessToken || accessToken === authHeader) return json({ error: "unauthorized" }, 401);

  let userId: string;
  let admin: ReturnType<typeof createClient>;
  try {
    const clients = getClients(accessToken);
    const { data, error } = await clients.userClient.auth.getUser(accessToken);
    if (error || !data.user) return json({ error: "unauthorized" }, 401);
    userId = data.user.id;
    admin = clients.admin;
  } catch {
    return json({ error: "authentication_unavailable" }, 503);
  }

  const url = new URL(req.url);
  const segments = url.pathname.split("/").filter(Boolean);
  let payload: Record<string, unknown> = {};
  if (req.method === "POST") {
    try {
      const parsed = await req.json();
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
        payload = parsed as Record<string, unknown>;
      }
    } catch {
      return json({ error: "invalid_json" }, 400);
    }
  }
  const action = typeof payload.action === "string"
    ? payload.action
    : segments.at(-1) ?? "health";
  const pathJobId = segments.length >= 3 && segments.at(-2) === "jobs"
    ? segments.at(-1)!
    : segments.length >= 4 && segments.at(-3) === "jobs"
      ? segments.at(-2)!
      : null;
  const jobId = typeof payload.job_id === "string" ? payload.job_id : pathJobId;

  if (req.method === "GET" && action === "health") {
    return json({ status: "ok", seedboxConfigured: seedboxConfig() !== null });
  }

  if ((req.method === "GET" && action === "jobs") || (req.method === "POST" && action === "list")) {
    const { data, error } = await admin.from("cloud_seedbox_jobs")
      .select("id,client_request_id,display_title,provider,status,progress,completed_bytes,total_bytes,remote_job_id,error_code,error_message,created_at,updated_at,last_polled_at")
      .eq("user_id", userId).order("created_at", { ascending: false }).limit(100);
    if (error) return json({ error: "job_list_failed" }, 500);
    return json({ jobs: (data ?? []).map((row) => safeJob(row as Record<string, unknown>)) });
  }

  if ((req.method === "GET" && jobId) || (req.method === "POST" && action === "get" && jobId)) {
    const { data, error } = await admin.from("cloud_seedbox_jobs")
      .select("*").eq("user_id", userId).eq("id", jobId).maybeSingle();
    if (error) return json({ error: "job_lookup_failed" }, 500);
    if (!data) return json({ error: "not_found" }, 404);
    return json({ job: safeJob(data as Record<string, unknown>) });
  }

  if (req.method === "POST" && (action === "jobs" || action === "create")) {
    const config = seedboxConfig();
    if (!config) return json({ error: "seedbox_not_configured" }, 503);
    const sourceRef = typeof payload.source_ref === "string" ? payload.source_ref.trim() : "";
    const title = typeof payload.title === "string" ? payload.title.trim().slice(0, 180) : "";
    const requestId = typeof payload.client_request_id === "string" ? payload.client_request_id : crypto.randomUUID();
    if (!sourceRef.startsWith("magnet:?") || sourceRef.length > 4096 || !infoHash(sourceRef)) {
      return json({ error: "invalid_source_ref" }, 400);
    }
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(requestId)) {
      return json({ error: "invalid_client_request_id" }, 400);
    }
    const sourceFingerprint = await fingerprint(sourceRef);
    const { data: duplicate } = await admin.from("cloud_seedbox_jobs").select("*")
      .eq("user_id", userId).eq("source_fingerprint", sourceFingerprint)
      .in("status", ["pending_dispatch", "queued", "preparing", "running", "cancel_requested"])
      .maybeSingle();
    if (duplicate) return json({ job: safeJob(duplicate as Record<string, unknown>), duplicate: true });

    const { data: inserted, error: insertError } = await admin.from("cloud_seedbox_jobs")
      .insert({
        user_id: userId,
        client_request_id: requestId,
        source_fingerprint: sourceFingerprint,
        source_ref: sourceRef,
        display_title: title,
        status: "pending_dispatch",
      }).select("*").single();
    if (insertError) {
      if (insertError.code === "23505") {
        const { data: existing } = await admin.from("cloud_seedbox_jobs").select("*")
          .eq("user_id", userId).eq("client_request_id", requestId).maybeSingle();
        if (existing) return json({ job: safeJob(existing as Record<string, unknown>), duplicate: true });
      }
      return json({ error: "job_create_failed" }, 500);
    }

    try {
      const remote = await upstream("/api/cloud/enqueue", "POST", {
        magnet: sourceRef,
        title,
      });
      const status = mapStatus(remote.status);
      const { data: updated, error: updateError } = await admin.from("cloud_seedbox_jobs")
        .update({
          status,
          remote_job_id: infoHash(sourceRef),
          progress: status === "completed" ? 100 : Number(remote.progress ?? 0),
          completed_bytes: Number(remote.completed_bytes ?? remote.file_size ?? 0),
          total_bytes: Number(remote.total_bytes ?? remote.file_size ?? 0),
          remote_metadata: {
            filename: typeof remote.filename === "string" ? remote.filename.slice(0, 180) : null,
          },
          updated_at: new Date().toISOString(),
        }).eq("user_id", userId).eq("id", inserted.id).select("*").single();
      if (updateError || !updated) return json({ error: "job_update_failed" }, 500);
      return json({ job: safeJob(updated as Record<string, unknown>) }, 202);
    } catch {
      await admin.from("cloud_seedbox_jobs").update({
        status: "failed",
        error_code: "seedbox_unavailable",
        error_message: "The Seedbox could not accept this job. Check its service and authentication configuration.",
        updated_at: new Date().toISOString(),
      }).eq("user_id", userId).eq("id", inserted.id);
      return json({ error: "seedbox_unavailable" }, 502);
    }
  }

  if (req.method === "POST" && action === "refresh" && jobId) {
    const config = seedboxConfig();
    if (!config) return json({ error: "seedbox_not_configured" }, 503);
    const { data: job } = await admin.from("cloud_seedbox_jobs").select("*")
      .eq("user_id", userId).eq("id", jobId).maybeSingle();
    if (!job) return json({ error: "not_found" }, 404);
    try {
      const query = new URLSearchParams({ name: String(job.display_title ?? "") });
      if (job.remote_job_id) query.set("id", String(job.remote_job_id));
      const remote = await upstream(`/api/cloud/status?${query.toString()}`, "GET");
      const status = mapStatus(remote.status);
      const { data: updated, error } = await admin.from("cloud_seedbox_jobs").update({
        status,
        progress: Math.max(0, Math.min(100, Number(remote.progress ?? (status === "completed" ? 100 : job.progress)))),
        completed_bytes: Math.max(0, Number(remote.completed_bytes ?? job.completed_bytes)),
        total_bytes: Math.max(0, Number(remote.total_bytes ?? job.total_bytes)),
        last_polled_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      }).eq("user_id", userId).eq("id", jobId).select("*").single();
      if (error || !updated) return json({ error: "job_update_failed" }, 500);
      return json({ job: safeJob(updated as Record<string, unknown>) });
    } catch {
      return json({ error: "seedbox_unavailable" }, 502);
    }
  }

  if (req.method === "POST" && action === "cancel" && jobId) {
    return json({
      error: "remote_cancel_not_supported",
      message: "The current Seedbox API does not expose a documented cancellation endpoint.",
    }, 501);
  }

  return json({ error: "not_found" }, 404);
});
