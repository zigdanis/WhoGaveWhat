/** Logs where an unexpected error happened. Its message stays out: it can quote names or gifts. */
export function logUnexpected(error: unknown): void {
  const stack = error instanceof Error ? error.stack?.split("\n").filter((line) => /^\s+at /.test(line)) : undefined;
  console.error("unexpected error", error instanceof Error ? error.name : typeof error, stack?.slice(0, 5).join("\n") ?? "");
}
