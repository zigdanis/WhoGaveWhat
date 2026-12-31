import type { Person, Gift } from "./journal";

/**
 * Everything encrypted here is AES-256-GCM: base64 of a 12-byte nonce, the ciphertext and a 16-byte tag. The app does
 * the same in `JournalCipher.swift` and `AgentKey.swift`; none of it can change without losing what is stored.
 */

/** What the passkey's secret is asked for with, and what the records' key is derived from it with. */
export const PASSKEY_INPUT = "whogavewhat";
export const RECORDS_KEY_INFO = "whogavewhat journal";
const AGENT_KEY_INFO = "whogavewhat agent";
const SEALED_KEY_LABEL = "key";
/** Records are padded to a multiple of this, or their size would tell how long a name is. */
const BLOCK = 128;

export interface SealedRecord {
  id: string;
  type: "person" | "gift";
  data: string;
}

export const importKey = (key: Uint8Array<ArrayBuffer>) =>
  crypto.subtle.importKey("raw", key, "AES-GCM", false, ["encrypt", "decrypt"]);

/** The label is authenticated, so one encrypted value cannot stand in for another. */
async function encrypt(key: CryptoKey, plain: Uint8Array<ArrayBuffer>, label: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const additionalData = new TextEncoder().encode(label);
  const sealed = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData }, key, plain));
  const bytes = new Uint8Array(iv.length + sealed.length);
  bytes.set(iv);
  bytes.set(sealed, iv.length);
  return bytes.toBase64();
}

/** Throws when the key or the label is another one, or the value was tampered with. */
async function decrypt(key: CryptoKey, value: string, label: string): Promise<Uint8Array<ArrayBuffer>> {
  const bytes = Uint8Array.fromBase64(value);
  const additionalData = new TextEncoder().encode(label);
  const algorithm = { name: "AES-GCM", iv: bytes.subarray(0, 12), additionalData };
  return new Uint8Array(await crypto.subtle.decrypt(algorithm, key, bytes.subarray(12)));
}

const recordLabel = ({ type, id }: Pick<SealedRecord, "type" | "id">) => `${type}:${id}`;

export function sealRecord(key: CryptoKey, type: SealedRecord["type"], id: string, data: Person | Gift): Promise<string> {
  const json = new TextEncoder().encode(JSON.stringify(data));
  const padded = new Uint8Array(Math.ceil(json.length / BLOCK) * BLOCK).fill(0x20);
  padded.set(json);
  return encrypt(key, padded, recordLabel({ type, id }));
}

export async function openRecord(key: CryptoKey, record: SealedRecord): Promise<unknown> {
  return JSON.parse(new TextDecoder().decode(await decrypt(key, record.data, recordLabel(record))));
}

/** The records' key from the copy that was encrypted with an agent's key. */
export async function openSealedKey(agentKey: string, sealedKey: string): Promise<string> {
  const secret = await crypto.subtle.importKey("raw", new TextEncoder().encode(agentKey), "HKDF", false, ["deriveKey"]);
  const key = await crypto.subtle.deriveKey(
    { name: "HKDF", hash: "SHA-256", salt: new Uint8Array(), info: new TextEncoder().encode(AGENT_KEY_INFO) },
    secret,
    { name: "AES-GCM", length: 256 },
    false,
    ["decrypt"],
  );
  return (await decrypt(key, sealedKey, SEALED_KEY_LABEL)).toBase64();
}
