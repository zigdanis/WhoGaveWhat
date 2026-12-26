import { readFileSync, readdirSync } from "node:fs";
import type { Case } from "./prompt-study-core.ts";

const dir = new URL("./cases1000/", import.meta.url);

/** Every benchmark case. Saved case indexes and the seeded sample depend on this file order. */
export function loadCases(): Case[] {
  const files = readdirSync(dir)
    .filter((f) => f.endsWith(".json"))
    .sort();
  const cases: Case[] = [];
  for (const file of files) {
    const part = file.replace(/^part-|\.json$/g, "");
    for (const item of JSON.parse(readFileSync(new URL(file, dir), "utf8")) as Case[]) cases.push({ ...item, part });
  }
  return cases;
}
