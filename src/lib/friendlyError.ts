import { reportError } from "@/lib/reportError";
export { escapeHtml } from "@/lib/emailLayout";

const TECHNICAL_ERROR_RE =
  /row-level security|violates|pgrst|duplicate key|foreign key|syntax error|permission denied|relation "|column "|jwt/i;

/**
 * Convert raw Supabase / Postgres / internal errors into a safe user-facing
 * message. Technical errors are silently reported to error_logs and replaced
 * with `fallback` so database/RLS internals are never exposed to end users.
 */
export function toFriendlyError(
  err: unknown,
  fallback: string,
  context?: string
): string {
  const rawMsg =
    typeof err === "string"
      ? err.trim()
      : err && typeof err === "object" && "message" in err && typeof (err as any).message === "string"
      ? (err as any).message.trim()
      : "";

  const isTechnical = !rawMsg || rawMsg === "{}" || TECHNICAL_ERROR_RE.test(rawMsg);

  if (isTechnical) {
    if (typeof window !== "undefined" && rawMsg) {
      reportError(new Error(`[${context || "app"}] ${rawMsg}`), "client");
    }
    return fallback;
  }

  return rawMsg;
}
