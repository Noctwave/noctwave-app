import { generateKeyPair, SignJWT } from "npm:jose@6.3.1";
import { handle, random } from "../functions/community-auth/login.ts";
import { hash } from "../functions/community-auth/mobile.ts";

function check(condition: unknown) {
  if (!condition) throw new Error("Unexpected login result");
}

Deno.test("OIDC: fail closed until configured, validate state, PKCE and signed claims", async () => {
  const { publicKey, privateKey } = await generateKeyPair("RS256");
  const base = "https://example.test/functions/v1/community-auth/";
  const config = { id: "123", secret: "test", callback: base + "callback" };
  const start = new Request(base + "start");
  const keys = async () => publicKey;
  const reject = () => {
    throw new Error("unexpected network call");
  };
  const challenge = await hash(random());
  const code = random();
  const mobile = {
    binding: { project: "test", key: random() },
    issue: async (mac: Uint8Array, value: string) => {
      check(mac.length === 32 && value === challenge);
      return code;
    },
  };
  const application = await handle(
    new Request(start.url + "?challenge=" + challenge),
    config,
    keys,
    reject,
    mobile,
  );
  const auth = new URL(application.headers.get("location")!);
  const authCookie = application.headers.get("set-cookie")!.split(";")[0];
  const tokenForApp = await new SignJWT({
    nonce: auth.searchParams.get("nonce"),
    name: "secret-profile",
  })
    .setProtectedHeader({ alg: "RS256" }).setIssuer(
      "https://oauth.telegram.org",
    ).setAudience("123")
    .setSubject("private-subject").setIssuedAt().setExpirationTime("2m").sign(
      privateKey,
    );
  const back = await handle(
    new Request(
      config.callback + "?code=private-telegram-code&state=" +
        auth.searchParams.get("state"),
      { headers: { cookie: authCookie } },
    ),
    config,
    keys,
    async () => Response.json({ id_token: tokenForApp }),
    mobile,
  );
  check(
    back.status === 302 &&
      back.headers.get("location") ===
        "com.noctwave.login://callback?code=" + code + "&state=" + challenge,
  );
  check(
    (await handle(start, { callback: config.callback }, keys, reject))
      .status === 503,
  );
  const response = await handle(start, config, keys, reject);
  check(response.status === 302);
  const dest = new URL(response.headers.get("location")!);
  const params = dest.searchParams;
  check(
    dest.origin === "https://oauth.telegram.org" &&
      params.get("scope") === "openid",
  );
  check(
    params.get("redirect_uri") === config.callback &&
      params.get("code_challenge_method") === "S256",
  );
  const cookie = response.headers.get("set-cookie")!.split(";")[0];
  const callback = (state: string) =>
    new Request(config.callback + "?code=abc&state=" + state, {
      headers: { cookie },
    });
  check((await handle(callback("wrong"), config, keys, reject)).status === 400);
  const request = callback(params.get("state")!);
  for (
    const bad of [
      new Request(request.url),
      new Request(request.url + "&code=second", { headers: { cookie } }),
      new Request(request.url + "&state=second", { headers: { cookie } }),
      new Request(request.url, {
        headers: { cookie: cookie.replace(/\.\d+$/, ".1") },
      }),
    ]
  ) {
    check((await handle(bad, config, keys, reject)).status === 400);
  }
  const denied = await handle(
    request,
    config,
    keys,
    async () => new Response("private-error", { status: 400 }),
  );
  check(
    denied.status === 401 && !(await denied.text()).includes("private-error"),
  );
  let success = "";
  for (
    const [nonce, audience, status, profile] of [
      ["wrong", "123", 401, false],
      [params.get("nonce"), "999", 401, false],
      [params.get("nonce"), "123", 200, false],
      [params.get("nonce"), "123", 200, true],
    ] as const
  ) {
    const token = await new SignJWT({
      nonce,
      ...(profile ? { preferred_username: "private-name" } : {}),
    }).setProtectedHeader({
      alg: "RS256",
    })
      .setIssuer("https://oauth.telegram.org").setAudience(audience)
      .setSubject("private-subject").setIssuedAt().setExpirationTime("2m").sign(
        privateKey,
      );
    const res = await handle(request, config, keys, async (url, init) => {
      check(url === "https://oauth.telegram.org/token");
      check(
        (init.body as URLSearchParams).get("code_verifier") ===
          cookie.split(".")[2],
      );
      return Response.json({ id_token: token });
    });
    check(
      res.status === status &&
        res.headers.get("set-cookie")?.includes("Max-Age=0"),
    );
    const text = await res.text();
    check(!text.includes("private-") && !text.includes(token));
    if (status === 200) {
      if (profile) check(text === success);
      success = text;
      check(text.includes("Аккаунт не создан"));
    }
  }
});
