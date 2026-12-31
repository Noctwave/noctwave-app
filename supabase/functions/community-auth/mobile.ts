import { random } from "./login.ts";

type Json = Record<string, unknown>;
export type Rpc = (
  op: string,
  args: Json,
  token_hash: string | null,
) => Promise<Json>;
const hex = (b: Uint8Array) =>
  Array.from(b, (n) => n.toString(16).padStart(2, "0")).join("");
export const hash = async (value: string) =>
  hex(
    new Uint8Array(
      await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value)),
    ),
  );
const secret = (value: unknown): value is string =>
  typeof value === "string" && /^[\w-]{43}$/.test(value);

export async function ticket(rpc: Rpc, mac: Uint8Array, challenge: string) {
  const code = random();
  const result = await rpc("ticket", {
    mac: hex(mac),
    challenge,
    code_hash: await hash(code),
  }, null);
  if (result.ok !== true) throw new Error("Ticket unavailable");
  return code;
}

function json(data: Json, status = 200) {
  return Response.json(data, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

export async function mobileAction(req: Request, rpc: Rpc) {
  const op = new URL(req.url).pathname.split("/").pop()!;
  if (
    ![
      "finish",
      "logout",
      "rename",
      "delete_account",
      "mine",
      "publish",
      "withdraw",
      "vote",
      "votes",
      "report",
    ].includes(op)
  ) {
    return json({ error: "invalid" }, 404);
  }
  if (
    req.method !== "POST" ||
    !req.headers.get("content-type")?.startsWith("application/json")
  ) {
    return json({ error: "invalid" }, 400);
  }
  let data: Json;
  try {
    const limit = op === "publish" ? 66000 : 2048;
    const buf = new Uint8Array(limit);
    let len = 0;
    if (!req.body) throw new Error();
    for await (const chunk of req.body) {
      if (len + chunk.length > limit) return json({ error: "invalid" }, 413);
      buf.set(chunk, len);
      len += chunk.length;
    }
    data = JSON.parse(
      new TextDecoder("utf-8", { fatal: true }).decode(buf.subarray(0, len)),
    );
    if (!data || Array.isArray(data) || typeof data !== "object") {
      throw new Error();
    }
  } catch {
    return json({ error: "invalid" }, 400);
  }
  try {
    if (op === "finish") {
      const { code, verifier, nick } = data;
      if (
        !secret(code) || !secret(verifier) ||
        (nick !== undefined && typeof nick !== "string")
      ) return json({ error: "invalid" }, 400);
      const token = random();
      const result = await rpc("finish", {
        code_hash: await hash(code),
        challenge: await hash(verifier),
        nick,
      }, await hash(token));
      if (result.nick && result.author) return json({ ...result, token });
      return json(result);
    }
    const token = req.headers.get("x-community-session");
    if (!secret(token)) return json({ error: "expired" }, 401);
    if (op === "delete_account") {
      if (!secret(data.code) || !secret(data.verifier)) {
        return json({ error: "confirmation" }, 400);
      }
      data = {
        code_hash: await hash(data.code),
        challenge: await hash(data.verifier),
      };
    }
    if (
      op === "publish" &&
      (data.version !== 1 || !Number.isInteger(data.duration_ms) ||
        ![1, 2].includes(Number(data.tracks)) ||
        typeof data.title !== "string" ||
        typeof data.body !== "string" || !data.title.trim())
    ) return json({ error: "invalid" }, 400);
    if (op === "vote" && ![-1, 0, 1].some((v) => data.value === v)) {
      return json({ error: "invalid" }, 400);
    }
    if (op === "votes" && (!Array.isArray(data.ids) || data.ids.length > 20)) {
      return json({ error: "invalid" }, 400);
    }
    const result = await rpc(op, data, await hash(token));
    return json(result, result.error === "expired" ? 401 : 200);
  } catch {
    return json({ error: "unavailable" }, 503);
  }
}
