import { createRemoteJWKSet } from "npm:jose@6.3.1";
import { handle } from "./login.ts";
import { mobileAction, type Rpc, ticket } from "./mobile.ts";

const keys = createRemoteJWKSet(
  new URL("https://oauth.telegram.org/.well-known/jwks.json"),
);
const config = {
  id: Deno.env.get("TELEGRAM_CLIENT_ID"),
  secret: Deno.env.get("TELEGRAM_CLIENT_SECRET"),
  callback: Deno.env.get("SUPABASE_URL") +
    "/functions/v1/community-auth/callback",
};

const project = Deno.env.get("SUPABASE_URL")!;
const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const key = Deno.env.get("COMMUNITY_IDENTITY_KEY");
const rpc: Rpc = async (op, args, token_hash) => {
  const response = await fetch(project + "/rest/v1/rpc/community_action", {
    method: "POST",
    redirect: "error",
    signal: AbortSignal.timeout(10000),
    headers: {
      "Content-Type": "application/json",
      apikey: service,
      Authorization: "Bearer " + service,
    },
    body: JSON.stringify({ op, args, token_hash }),
  });
  if (!response.ok) throw new Error("Community unavailable");
  return await response.json();
};

// No request, claim or provider response logging.
Deno.serve((request) =>
  request.method === "POST" ? mobileAction(request, rpc) : handle(
    request,
    config,
    keys,
    fetch,
    key
      ? {
        binding: { project, key },
        issue: (mac, challenge) => ticket(rpc, mac, challenge),
      }
      : undefined,
  )
);
