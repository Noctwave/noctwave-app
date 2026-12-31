import { base64url, jwtVerify, type JWTVerifyGetKey } from "npm:jose@6.3.1";

export const issuer = "https://oauth.telegram.org";

// Only this boundary sees Telegram claims. The browser probe has no binding key.
export async function verifyTelegram(
  token: string,
  keys: JWTVerifyGetKey,
  client: string,
  nonce: string,
  binding?: { project: string; key: string },
): Promise<Uint8Array | null> {
  const { payload } = await jwtVerify(token, keys, {
    issuer,
    audience: client,
    algorithms: ["RS256"],
    requiredClaims: ["sub", "exp", "iat", "nonce"],
    maxTokenAge: "3m",
    clockTolerance: 5,
  });
  if (
    !nonce || payload.nonce !== nonce ||
    typeof payload.sub !== "string" || !payload.sub ||
    !client || payload.aud !== client ||
    (payload.azp !== undefined && payload.azp !== client)
  ) throw new Error("Invalid Telegram login");

  if (!binding) return null;
  const keyBytes = new Uint8Array(base64url.decode(binding.key));
  if (
    !binding.project || keyBytes.length !== 32 ||
    base64url.encode(keyBytes) !== binding.key
  ) {
    throw new Error("Invalid identity configuration");
  }
  const key = await crypto.subtle.importKey(
    "raw",
    keyBytes,
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const context = JSON.stringify([
    "noctwave/community/identity/v1",
    binding.project,
    issuer,
    client,
    payload.sub,
  ]);
  return new Uint8Array(
    await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(context)),
  );
}
