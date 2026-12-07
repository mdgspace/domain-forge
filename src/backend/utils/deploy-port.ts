export function normalizeContainerPort(value: unknown): number | null {
  if (typeof value !== "string" && typeof value !== "number") return null;
  const text = String(value).trim();
  const port = Number(text);
  return /^\d+$/.test(text) && Number.isSafeInteger(port) && port >= 1 && port <= 65535
    ? port
    : null;
}
