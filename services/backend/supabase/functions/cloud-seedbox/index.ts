import { createClient } from "npm:@supabase/supabase-js@2.120.1";

const json = (body: unknown, status = 200) =>
  Response.json(body, { status, headers: { "Cache-Control": "no-store" } });

function key(name: string): string { return Deno.env.get(name) ?? ""; }

function keyMap(name: string): Record<string, string> {
  try { return JSON.parse(key(name)) as Record<string, string>; } catch { return {}; }
}

function clients(accessToken: string) {
  const url = key("SUPABASE_URL");
  const publishable = keyMap("SUPABASE_PUBLISHABLE_KEYS").default ?? key("SUPABASE_ANON_KEY");
  const secret = keyMap("SUPABASE_SECRET_KEYS").default ?? key("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !publishable || !secret) throw new Error("Supabase credentials are not configured.");
  const user = createClient(url, publishable, {
    global: { headers: { Authorization: `Bearer ${accessToken}` } },
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const admin = createClient(url, secret, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  return { user, admin };
}

function allowedHosts(): Set<string> {
  return new Set(key("NIGHTFLIX_ALLOWED_HOSTS").split(",")
    .map((host) => host.trim().toLowerCase()).filter(Boolean));
}

function approvedSource(raw: unknown): URL | null {
  if (typeof raw !== "string" || raw.length < 8 || raw.length > 4096) return null;
  try {
    const url = new URL(raw);
    if (url.protocol !== "https:" || url.username || url.password ||
        url.port || url.hash || !allowedHosts().has(url.hostname.toLowerCase())) return null;
    if (url.hostname === "localhost" || url.hostname.endsWith(".localhost") ||
        url.hostname.endsWith(".local") || url.hostname.endsWith(".internal") ||
        /^\d{1,3}(\.\d{1,3}){3}$/.test(url.hostname) || url.hostname.includes(":")) return null;
    return url;
  } catch { return null; }
}

async function sha256(value: string): Promise<string> {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(bytes)].map((v) => v.toString(16).padStart(2, "0")).join("");
}

function safeJob(row: Record<string, unknown>) {
  return {
    id: row.id, client_request_id: row.client_request_id,
    display_title: row.display_title, provider: row.provider, status: row.status,
    progress: row.progress, completed_bytes: row.completed_bytes,
    total_bytes: row.total_bytes, source_host: row.source_host,
    error_code: row.error_code, error_message: row.error_message,
    created_at: row.created_at, updated_at: row.updated_at,
  };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204 });
  const auth = req.headers.get("Authorization") ?? "";
  const token = auth.startsWith("Bearer ") ? auth.slice(7).trim() : "";
  if (!token) return json({ error: "unauthorized" }, 401);

  let userId = "";
  let admin: ReturnType<typeof createClient>;
  try {
    const c = clients(token);
    const { data, error } = await c.user.auth.getUser(token);
    if (error || !data.user) return json({ error: "unauthorized" }, 401);
    userId = data.user.id;
    admin = c.admin;
  } catch { return json({ error: "service_unavailable" }, 503); }

  let body: Record<string, unknown> = {};
  if (req.method === "POST") {
    try {
      const value = await req.json();
      if (value && typeof value === "object" && !Array.isArray(value)) body = value;
    } catch { return json({ error: "invalid_json" }, 400); }
  }
  const action = typeof body.action === "string" ? body.action : "health";
  const jobId = typeof body.job_id === "string" ? body.job_id : "";

  if (action === "health") return json({
    status: "ok", provider: "android_device",
    authorizedHostsConfigured: allowedHosts().size > 0,
  });

  if (action === "list") {
    const { data, error } = await admin.from("cloud_seedbox_jobs")
      .select("id,client_request_id,display_title,provider,status,progress,completed_bytes,total_bytes,source_host,error_code,error_message,created_at,updated_at")
      .eq("user_id", userId).order("created_at", { ascending: false }).limit(100);
    if (error) return json({ error: "job_list_failed" }, 500);
    return json({ jobs: (data ?? []).map((row) => safeJob(row as Record<string, unknown>)) });
  }

  if (action === "create") {
    const source = approvedSource(body.source_url);
    if (!source) return json({
      error: "source_not_authorized",
      message: "Use an HTTPS direct-media URL from a provider explicitly approved by the project.",
    }, 400);
    const requestId = typeof body.client_request_id === "string" ? body.client_request_id : "";
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(requestId)) {
      return json({ error: "invalid_client_request_id" }, 400);
    }
    const title = typeof body.title === "string"
      ? body.title.replace(/[\u0000-\u001f\u007f]/g, "").trim().slice(0, 180) : "";
    const { data, error } = await admin.from("cloud_seedbox_jobs").insert({
      user_id: userId, client_request_id: requestId,
      source_fingerprint: await sha256(source.toString()),
      source_ref: null, source_host: source.hostname.toLowerCase(),
      display_title: title || "Device download",
      provider: "android_device", status: "queued",
    }).select("id,client_request_id,display_title,provider,status,progress,completed_bytes,total_bytes,source_host,error_code,error_message,created_at,updated_at").single();
    if (error) {
      if (error.code === "23505") return json({ error: "duplicate_active_job" }, 409);
      return json({ error: "job_create_failed" }, 500);
    }
    return json({ job: safeJob(data as Record<string, unknown>) }, 201);
  }

  if (action === "get" || action === "refresh") {
    if (!jobId) return json({ error: "job_id_required" }, 400);
    const { data, error } = await admin.from("cloud_seedbox_jobs")
      .select("id,client_request_id,display_title,provider,status,progress,completed_bytes,total_bytes,source_host,error_code,error_message,created_at,updated_at")
      .eq("user_id", userId).eq("id", jobId).maybeSingle();
    if (error) return json({ error: "job_lookup_failed" }, 500);
    if (!data) return json({ error: "not_found" }, 404);
    return json({ job: safeJob(data as Record<string, unknown>) });
  }

  if (!jobId) return json({ error: "job_id_required" }, 400);
  const { data: current, error: readError } = await admin.from("cloud_seedbox_jobs")
    .select("id,status,completed_bytes,total_bytes").eq("user_id", userId)
    .eq("id", jobId).maybeSingle();
  if (readError) return json({ error: "job_lookup_failed" }, 500);
  if (!current) return json({ error: "not_found" }, 404);

  if (action === "cancel") {
    if (["completed", "failed", "cancelled"].includes(current.status)) {
      return json({ error: "job_not_cancellable" }, 409);
    }
    const { data, error } = await admin.from("cloud_seedbox_jobs")
      .update({ status: "cancelled", updated_at: new Date().toISOString() })
      .eq("user_id", userId).eq("id", jobId)
      .select("id,client_request_id,display_title,provider,status,progress,completed_bytes,total_bytes,source_host,error_code,error_message,created_at,updated_at").single();
    if (error) return json({ error: "job_cancel_failed" }, 500);
    return json({ job: safeJob(data as Record<string, unknown>) });
  }

  if (action === "progress") {
    const allowed = new Set(["downloading", "paused", "completed", "failed", "cancelled"]);
    const status = typeof body.status === "string" ? body.status : "downloading";
    if (!allowed.has(status)) return json({ error: "invalid_status" }, 400);
    const done = Number(body.completed_bytes);
    const total = Number(body.total_bytes);
    if (!Number.isSafeInteger(done) || done < 0 || !Number.isSafeInteger(total) ||
        total < 0 || (total > 0 && done > total) || done > 50_000_000_000 ||
        (status === "completed" && (total === 0 || done !== total))) {
      return json({ error: "invalid_progress" }, 400);
    }
    if (["completed", "failed", "cancelled"].includes(current.status)) {
      return json({ error: "job_already_finished" }, 409);
    }
    const progress = total > 0 ? Math.min(100, (done / total) * 100) : 0;
    const errorCode = status === "failed" && typeof body.error_code === "string"
      ? body.error_code.slice(0, 80) : null;
    const errorMessage = status === "failed" && typeof body.error_message === "string"
      ? body.error_message.replace(/[\u0000-\u001f\u007f]/g, "").slice(0, 500) : null;
    const { data, error } = await admin.from("cloud_seedbox_jobs").update({
      status, completed_bytes: done, total_bytes: total, progress,
      error_code: errorCode, error_message: errorMessage,
      updated_at: new Date().toISOString(),
    }).eq("user_id", userId).eq("id", jobId)
      .select("id,client_request_id,display_title,provider,status,progress,completed_bytes,total_bytes,source_host,error_code,error_message,created_at,updated_at").single();
    if (error) return json({ error: "job_progress_update_failed" }, 500);
    return json({ job: safeJob(data as Record<string, unknown>) });
  }
  return json({ error: "not_found" }, 404);
});
