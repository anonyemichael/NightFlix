import { createClient } from "@supabase/supabase-js";

const required = ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"];
for (const key of required) {
  if (!process.env[key]) throw new Error(`Missing required environment variable: ${key}`);
}

const supabase = createClient(
  process.env.SUPABASE_URL,
  process.env.SUPABASE_SERVICE_ROLE_KEY,
  { auth: { persistSession: false, autoRefreshToken: false } },
);

const allowedHosts = new Set(
  (process.env.NIGHTFLIX_ALLOWED_HOSTS ?? "")
    .split(",")
    .map((host) => host.trim().toLowerCase())
    .filter(Boolean),
);
const pollMs = Math.max(3000, Number(process.env.POLL_INTERVAL_MS ?? 8000));
const maxBytes = Math.max(1, Number(process.env.MAX_DOWNLOAD_BYTES ?? 524288000));

console.info(JSON.stringify({
  event: "worker_started",
  service: "nightflix-worker",
  authorizedHostsConfigured: allowedHosts.size > 0,
  maxDownloadBytes: maxBytes,
}));

function isAllowedSource(raw) {
  try {
    const url = new URL(raw);
    return url.protocol === "https:" &&
      !url.username && !url.password &&
      allowedHosts.has(url.hostname.toLowerCase());
  } catch {
    return false;
  }
}

async function pollOnce() {
  // Job creation remains disabled in the app until an authorized provider
  // adapter is configured. This worker deliberately refuses arbitrary URLs,
  // magnet links, private hosts, and providers not explicitly allowlisted.
  if (allowedHosts.size === 0) return;

  const { data: jobs, error } = await supabase
    .from("cloud_seedbox_jobs")
    .select("id,user_id,source_ref,display_title,status")
    .eq("status", "pending_dispatch")
    .order("created_at", { ascending: true })
    .limit(5);

  if (error) {
    console.error(JSON.stringify({ event: "queue_read_failed", message: error.message }));
    return;
  }

  for (const job of jobs ?? []) {
    // Atomic compare-and-set prevents two workers from claiming the same row.
    const { data: claimed, error: claimError } = await supabase
      .from("cloud_seedbox_jobs")
      .update({ status: "preparing", updated_at: new Date().toISOString() })
      .eq("id", job.id)
      .eq("status", "pending_dispatch")
      .select("id,user_id,source_ref,display_title")
      .maybeSingle();

    if (claimError || !claimed) continue;

    if (!isAllowedSource(claimed.source_ref)) {
      await supabase.from("cloud_seedbox_jobs").update({
        status: "failed",
        error_code: "source_not_authorized",
        error_message: "This source is not an approved HTTPS media host.",
        updated_at: new Date().toISOString(),
      }).eq("id", claimed.id);
      continue;
    }

    // Deliberately fail closed until the provider-specific authorization and
    // storage adapter is configured. Never fetch an arbitrary user URL here.
    await supabase.from("cloud_seedbox_jobs").update({
      status: "failed",
      error_code: "provider_adapter_not_configured",
      error_message: "No approved provider adapter is enabled for this source.",
      updated_at: new Date().toISOString(),
    }).eq("id", claimed.id);
  }
}

let stopping = false;
process.on("SIGTERM", () => { stopping = true; });
process.on("SIGINT", () => { stopping = true; });

while (!stopping) {
  try {
    await pollOnce();
  } catch (error) {
    console.error(JSON.stringify({
      event: "worker_iteration_failed",
      message: error instanceof Error ? error.message : "Unknown worker error",
    }));
  }
  await new Promise((resolve) => setTimeout(resolve, pollMs));
}
