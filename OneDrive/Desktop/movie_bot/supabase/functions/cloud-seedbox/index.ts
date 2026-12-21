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

function allowedHosts(): Set<string> {
  return new Set((Deno.env.get("NIGHTFLIX_ALLOWED_HOSTS") ?? "")
    .split(",").map((host) => host.trim().toLowerCase()).filter(Boolean));
}

function validateSource(raw: unknown): URL | null {
  if (typeof raw !== "string" || raw.length < 8 || raw.length > 4096) return null;
  try {
    const url = new URL(raw);
    if (url.protocol !== "https:" || url.username || url.password ||
        url.port !== "" || url.hash || !allowedHosts().has(url.hostname.toLowerCase())) return null;
    if (url.hostname === "localhost" || url.hostname.endsWith(".localhost") ||
        url.hostname.endsWith(".local") || /^\d{1,3}(\.\d{1,3}){3}$/.test(url.hostname) ||
        url.hostname.includes(":")) return null;
    return url;
  } catch { return null; }
}

async function fingerprint(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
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
    storage_path: row.storage_path,
    error_code: row.error_code,
    error_message: row.error_message,
    created_at: row.created_at,
    updated_at: row.updated_at,
    last_polled_at: row.last_polled_at,
  };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204 });
  const authHeader = req.headers.get("Authorization") ?? "";
  const accessToken = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";
  if (!accessToken) return json({ error: "unauthorized" }, 401);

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

  let payload: Record<string, unknown> = {};
  if (req.method === "POST") {
    try {
      const parsed = await req.json();
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) payload = parsed;
    } catch { return json({ error: "invalid_json" }, 400); }
  }
  const action = typeof payload.action === "string" ? payload.action : "health";
  const jobId = typeof payload.job_id === "string" ? payload.job_id : "";

  if (action === "health") {
    return json({
      status: "ok",
      provider: "render_worker",
      authorizedHostsConfigured: allowedHosts().size > 0,
    });
  }

  if (action === "list") {
    const { data, error } = await admin.from("cloud_seedbox_jobs")
      .select("id,client_request_id,display_title,provider,status,progress,completed_bytes,total_bytes,storage_path,error_code,error_message,created_at,updated_at,last_polled_at")
      .eq("user_id", userId).order("created_at", { ascending: false }).limit(100);
    if (error) return json({ error: "job_list_failed" }, 500);
    return json({ jobs: (data ?? []).map((row) => safeJob(row as Record<string, unknown>)) });
  }

  if (action === "create") {
    if (allowedHosts().size === 0) {
      return json({ error: "authorized_hosts_not_configured", message: "Cloud downloads are not enabled until approved source hosts are configured." }, 503);
    }
    const source = validateSource(payload.source_url);
    if (!source) return json({ error: "source_not_authorized", message: "Use an HTTPS direct-media URL from an approved provider." }, 400);
    const requestId = typeof payload.client_request_id === "string" ? payload.client_request_id : "";
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(requestId)) {
      return json({ error: "invalid_client_request_id" }, 400);
    }
    const title = typeof payload.title === "string"
      ? payload.title.replace(/[\u0000-\u001f\u007f]/g, "").trim().slice(0, 180)
      : "";
    const { data, error } = await admin.from("cloud_seedbox_jobs").insert({
      user_id: userId,
      client_request_id: requestId,
      source_fingerprint: await fingerprint(source.toString()),
      source_ref: source.toString(),
      display_title: title || "Cloud media",
      provider: "render_worker",
      status: "pending_dispatch",
    }).select("*").single();
    if (error) {
      if (error.code === "23505") return json({ error: "duplicate_active_job" }, 409);
      return json({ error: "job_create_failed" }, 500);
    }
    return json({ job: safeJob(data as Record<string, unknown>) }, 201);
  }

  if (!jobId) return json({ error: "job_id_required" }, 400);

  if (action === "get" || action === "refresh") {
    const { data, error } = await admin.from("cloud_seedbox_jobs").select("*")
      .eq("user_id", userId).eq("id", jobId).maybeSingle();
    if (error) return json({ error: "job_lookup_failed" }, 500);
    if (!data) return json({ error: "not_found" }, 404);
    return json({ job: safeJob(data as Record<string, unknown>) });
  }

  if (action === "cancel") {
    const { data: current, error: readError } = await admin.from("cloud_seedbox_jobs")
      .select("id,status").eq("user_id", userId).eq("id", jobId).maybeSingle();
    if (readError) return json({ error: "job_lookup_failed" }, 500);
    if (!current) return json({ error: "not_found" }, 404);
    if (["completed", "failed", "cancelled"].includes(current.status)) {
      return json({ error: "job_not_cancellable", message: "This job has already finished." }, 409);
    }
    const nextStatus = ["pending_dispatch", "queued"].includes(current.status)
      ? "cancelled" : "cancel_requested";
    const { data, error } = await admin.from("cloud_seedbox_jobs")
      .update({ status: nextStatus, updated_at: new Date().toISOString() })
      .eq("user_id", userId).eq("id", jobId).select("*").single();
    if (error) return json({ error: "job_cancel_failed" }, 500);
    return json({ job: safeJob(data as Record<string, unknown>) });
  }

  if (action === "download") {
    const { data: job, error } = await admin.from("cloud_seedbox_jobs")
      .select("storage_path,status").eq("user_id", userId).eq("id", jobId).maybeSingle();
    if (error) return json({ error: "job_lookup_failed" }, 500);
    if (!job) return json({ error: "not_found" }, 404);
    if (job.status !== "completed" || !job.storage_path) return json({ error: "media_not_ready" }, 409);
    const { data, error: signError } = await admin.storage.from("nightflix-media")
      .createSignedUrl(job.storage_path, 600);
    if (signError || !data?.signedUrl) return json({ error: "download_link_failed" }, 500);
    return json({ signed_url: data.signedUrl, expires_in: 600 });
  }

  return json({ error: "not_found" }, 404);
});
