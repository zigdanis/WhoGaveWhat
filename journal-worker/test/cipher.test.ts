import { describe, expect, it } from "vitest";
import { importKey, openRecord, openSealedKey, sealRecord } from "../src/cipher";

const recordsKey = new Uint8Array(32).fill(7);
const ann = { name: "Аня", colorHex: null };

describe("a record", () => {
  const seal = async (name: string, id = "ann") => ({
    id,
    type: "person" as const,
    data: await sealRecord(await importKey(recordsKey), "person", id, { ...ann, name }),
  });

  it("opens only with its own key, type and ID", async () => {
    const record = await seal("Аня");
    const key = await importKey(recordsKey);
    expect(await openRecord(key, record)).toEqual(ann);
    const foreign = await importKey(new Uint8Array(32));
    await expect(openRecord(foreign, record)).rejects.toThrow();
    await expect(openRecord(key, { ...record, type: "gift" })).rejects.toThrow();
    await expect(openRecord(key, { ...record, id: "bob" })).rejects.toThrow();
  });

  it("does not show how long the name is, or that two are the same", async () => {
    const [short, long, again] = [await seal("Я"), await seal("Александр Сергеевич"), await seal("Я")];
    expect(long.data).toHaveLength(short.data.length);
    expect(again.data).not.toBe(short.data);
    expect((await seal("я".repeat(100))).data.length).toBeGreaterThan(short.data.length);
  });
});

/** The app made these from a passkey whose secret is 32 bytes of 1; `JournalCipherTests.swift` has the way back. */
describe("what the app encrypted", () => {
  const RECORDS_KEY = "ZynczyfCPXTkLy03+gBl1aJ9G+4i4lxThrZ8wL+K8u0=";

  it("opens as a record", async () => {
    const data =
      "bjf3IOnaCq/mexTeqsvvNWFRuwpufaGZl1xUQec+3uVHD8L0FsyoptMWBceKFBvZoJct2TrsIOYfWlOBa15e/KZ7P1mhWp5KEggEg8gxxBEwEHVK4NVtfahwYR0hNEMypIZUnusZ4UAZVDE9gHa8GaKgLpAcOe/alIyt+qsvKpZ+zYQK1orMOPQ18WnGMeh2fIAScrv2wRqzCDEA";
    const key = await importKey(Uint8Array.fromBase64(RECORDS_KEY));
    expect(await openRecord(key, { id: "anna", type: "person", data })).toMatchObject({ name: "Аня" });
  });

  it("opens as the records' key with the agent's key", async () => {
    const sealedKey = "StcaymJGxOjhyVsY918JDYps1aOSHWP3yma9/VKLPy/DF9ACQ3ajpRpDCcvzc1WPdDKeWyxlxxmFeJHM";
    expect(await openSealedKey("whogavewhat_test", sealedKey)).toBe(RECORDS_KEY);
    await expect(openSealedKey("whogavewhat_other", sealedKey)).rejects.toThrow();
  });
});
