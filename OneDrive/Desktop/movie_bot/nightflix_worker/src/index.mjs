import { createClient } from "@supabase/supabase-js";
import { Agent, fetch as undiciFetch } from "undici";
import { lookup } from "node:dns/promises";
import { isIP } from "node:net";
import { Readable } from "node:stream";

for (const key of ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"]) {
  if (!process.env[key]) throw new Error(`Missing required environment variable: ${key}`);
}

const supabase = createClient(process.env.SUPABASE_URL, process.env.SUPABASE_SERVICE_ROLE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const allowedHosts = new Set((process.env.NIGHTFLIX_ALLOWED_HOSTS ?? "")
  .split(",").map((host) => host.trim().toLowerCase()).filter(Boolean));
const pollMs = Math.max(3000, Number(process.env.POLL_INTERVAL_MS ?? 8000));
const maxBytes = Math.max(1, Number(process.env.MAX_DOWNLOAD_BYTES ?? 524288000));
const bucket = "nightflix-media";

function isPublicIpv4(address) {
  const p = address.split(".").map(Number);
  if (p.length !== 4 || p.some((n) => !Number.isInteger(n) || n < 0 || n > 255)) return false;
  const [a,b] = p;
  return !(a === 0 || a === 10 || a === 127 || a >= 224 ||
    (a === 100 && b >= 64 && b <= 127) ||
    (a === 169 && b === 254) ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && (b === 168 || (b === 0 && (p[2] === 0 || p[2] === 2))) ||
    (a === 198 && (b === 18 || b === 19 || (b === 51 && p[2] === 100))) ||
    (a === 203 && b === 0 && p[2] === 113));
}

async function pinnedDispatcher(hostname) {
  const records = await lookup(hostname, { all: true, family: 4, verbatim: true });
  const record = records.find((entry) => isIP(entry.address) === 4 && isPublicIpv4(entry.address));
  if (!record) throw new Error("source_host_not_public");
  return new Agent({
    connect: {
      lookup: (_host, _options, callback) => callback(null, record.address, 4),
      servername: hostname,
    },
  });
}

function safeSource(raw) {
  const url = new URL(raw);
  if (url.protocol !== "https:" || url.username || url.password || url.port ||
      url.hash || !allowedHosts.has(url.hostname.toLowerCase()) ||
      isIP(url.hostname) !== 0) throw new Error("source_not_authorized");
  return url;
}

function safeFileName(title, contentType) {
  const base = (title || "media").normalize("NFKC")
    .replace(/[^a-zA-Z0-9._-]+/g, "_").replace(/^\.+/, "").slice(0, 80) || "media";
  const ext = contentType.includes("webm") ? ".webm"
    : contentType.includes("matroska") ? ".mkv"
    : contentType.includes("mp4") ? ".mp4" : ".bin";
  return base.endsWith(ext) ? base : base + ext;
}

async function updateJob(id, patch) {
  const { error } = await supabase.from("cloud_seedbox_jobs")
    .update({ ...patch, updated_at: new Date().toISOString() }).eq("id", id);
  if (error) throw error;
}

async function processJob(job) {
  let dispatcher;
  let objectPath;
  try {
    const source = safeSource(job.source_ref);
    dispatcher = await pinnedDispatcher(source.hostname);
    const response = await undiciFetch(source, {
      method: "GET",
      redirect: "error",
      dispatcher,
      headers: { "Accept": "video/mp4,video/webm,video/x-matroska,application/octet-stream" },
      signal: AbortSignal.timeout(15 * 60 * 1000),
    });
    if (!response.ok || !response.body) throw new Error(`source_http_${response.status}`);

    const contentType = (response.headers.get("content-type") ?? "application/octet-stream")
      .split(";")[0].trim().toLowerCase();
    if (!["video/mp4", "video/webm", "video/x-matroska", "application/octet-stream"].includes(contentType)) {
      throw new Error("unsupported_media_type");
    }
    const declared = Number(response.headers.get("content-length") ?? 0);
    if (declared > maxBytes) throw new Error("file_too_large");

    const fileName = safeFileName(job.display_title, contentType);
    objectPath = `${job.user_id}/${job.id}/${fileName}`;
    let completed = 0;
    let lastUpdate = 0;
    const sourceStream = Readable.from((async function* () {
      for await (const chunk of response.body) {
        const buffer = Buffer.from(chunk);
        completed += buffer.length;
        if (completed > maxBytes) throw new Error("file_too_large");
        if (completed - lastUpdate >= 1024 * 1024) {
          lastUpdate = completed;
          await updateJob(job.id, {
            status: "running",
            completed_bytes: completed,
            total_bytes: declared || 0,
            progress: declared > 0 ? Math.min(99, completed / declared * 100) : 0,
          });
          const { data: latest } = await supabase.from("cloud_seedbox_jobs")
            .select("status").eq("id", job.id).maybeSingle();
          if (latest?.status === "cancel_requested") throw new Error("cancel_requested");
        }
        yield buffer;
      }
    })());

    const { error: uploadError } = await supabase.storage.from(bucket).upload(
      objectPath,
      sourceStream,
      { contentType, upsert: false, duplex: "half" },
    );
    if (uploadError) throw uploadError;

    const { data: latest } = await supabase.from("cloud_seedbox_jobs")
      .select("status").eq("id", job.id).maybeSingle();
    if (latest?.status === "cancel_requested") {
      await supabase.storage.from(bucket).remove([objectPath]);
      await updateJob(job.id, { status: "cancelled", storage_path: null });
      return;
    }
    await updateJob(job.id, {
      status: "completed",
      progress: 100,
      completed_bytes: completed,
      total_bytes: declared || completed,
      storage_path: objectPath,
      error_code: null,
      error_message: null,
    });
  } catch (error) {
    if (objectPath) await supabase.storage.from(bucket).remove([objectPath]);
    const message = error instanceof Error ? error.message : "transfer_failed";
    await updateJob(job.id, {
      status: message === "cancel_requested" ? "cancelled" : "failed",
      error_code: message.slice(0, 80),
      error_message: "The authorized media transfer could not be completed.",
    });
    console.error(JSON.stringify({ event: "job_failed", jobId: job.id, code: message.slice(0, 80) }));
  } finally {
    if (dispatcher) await dispatcher.close();
  }
}

async function pollOnce() {
  if (allowedHosts.size === 0) return;
  const { data: jobs, error } = await supabase.rpc("claim_next_cloud_media_job");
  if (error) {
    console.error(JSON.stringify({ event: "queue_claim_failed", message: error.message }));
    return;
  }
  for (const job of jobs ?? []) await processJob(job);
}

console.info(JSON.stringify({
  event: "worker_started",
  service: "nightflix-worker",
  authorizedHostsConfigured: allowedHosts.size > 0,
  maxDownloadBytes: maxBytes,
}));
let stopping = false;
process.on("SIGTERM", () => { stopping = true; });
process.on("SIGINT", () => { stopping = true; });
while (!stopping) {
  try { await pollOnce(); }
  catch (error) {
    console.error(JSON.stringify({ event: "worker_iteration_failed", message: error instanceof Error ? error.message : "unknown" }));
  }
  await new Promise((resolve) => setTimeout(resolve, pollMs));
}
