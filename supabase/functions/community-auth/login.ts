import { base64url, type JWTVerifyGetKey } from "npm:jose@6.3.1";
import { issuer, verifyTelegram } from "./identity.ts";

const cookie = "__Host-nw-login";
const attributes = "Path=/; Secure; HttpOnly; SameSite=Lax";
export const random = () =>
  base64url.encode(crypto.getRandomValues(new Uint8Array(32)));
const bytes = (s: string) => new TextEncoder().encode(s);
const failure = "Вход не подтверждён. Начни проверку заново.";

function reply(
  text: string,
  status: number,
  extra: Record<string, string> = {},
) {
  return new Response(text, {
    status,
    headers: {
      "Content-Type": "text/plain; charset=utf-8",
      "Cache-Control": "no-store",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
      "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'",
      ...extra,
    },
  });
}

export type Mobile = {
  binding: { project: string; key: string };
  issue: (mac: Uint8Array, challenge: string) => Promise<string>;
};

export async function handle(
  req: Request,
  config: { id?: string; secret?: string; callback: string },
  keys: JWTVerifyGetKey,
  exchange: (url: string, init: RequestInit) => Promise<Response>,
  mobile?: Mobile,
) {
  const { id, secret, callback } = config;
  const url = new URL(req.url);
  const route = url.pathname.split("/").pop();
  if (req.method !== "GET") return reply("Method not allowed", 405);
  if (route !== "start" && route !== "callback") return reply("Not found", 404);
  if (!id || !secret) {
    return reply("Вход через Telegram пока не настроен.", 503);
  }
  if (route === "start") {
    const app = url.searchParams.get("challenge");
    if (app !== null && (!/^[0-9a-f]{64}$/.test(app) || !mobile)) {
      return reply(failure, 400);
    }
    const state = random() + (app ? "_" + app : ""),
      nonce = random(),
      verifier = random();
    const challenge = base64url.encode(
      new Uint8Array(await crypto.subtle.digest("SHA-256", bytes(verifier))),
    );
    const params = new URLSearchParams({
      client_id: id,
      redirect_uri: callback,
      response_type: "code",
      scope: "openid",
      state,
      nonce,
      code_challenge: challenge,
      code_challenge_method: "S256",
    });
    return reply("", 302, {
      Location: issuer + "/auth?" + params,
      "Set-Cookie":
        `${cookie}=${state}.${nonce}.${verifier}.${Date.now()}; ${attributes}; Max-Age=180`,
    });
  }
  const clear = { "Set-Cookie": `${cookie}=; ${attributes}; Max-Age=0` };
  const value = req.headers.get("cookie")?.split(/;\s*/).find((c) =>
    c.startsWith(cookie + "=")
  );
  const [state, nonce, verifier, time] =
    value?.slice(cookie.length + 1).split(".") ?? [];
  const age = Date.now() - Number(time);
  const code = url.searchParams.get("code");
  if (!value || !Number.isFinite(age) || age < 0 || age > 180000) {
    return reply(
      "Проверка истекла или браузер изменился. Открой начало проверки в том же браузере.",
      400,
      clear,
    );
  }
  if (
    !code || !nonce || !verifier || !state ||
    url.searchParams.getAll("code").length !== 1 ||
    url.searchParams.getAll("state").length !== 1 ||
    state !== url.searchParams.get("state") ||
    url.searchParams.has("error")
  ) {
    return reply(failure, 400, clear);
  }
  let stage = "обмен кода";
  try {
    const res = await exchange(issuer + "/token", {
      method: "POST",
      redirect: "error",
      signal: AbortSignal.timeout(8000),
      headers: { Authorization: "Basic " + btoa(id + ":" + secret) },
      body: new URLSearchParams({
        grant_type: "authorization_code",
        code,
        redirect_uri: callback,
        client_id: id,
        code_verifier: verifier,
      }),
    });
    if (!res.ok) {
      return reply(
        "Telegram отклонил обмен кода. Начни проверку заново.",
        401,
        clear,
      );
    }
    stage = "проверка подписи и полей";
    const { id_token } = await res.json();
    const app = /^[\w-]{43}_([a-f0-9]{64})$/.exec(state)?.[1];
    const mac = await verifyTelegram(
      id_token,
      keys,
      id,
      nonce,
      app ? mobile?.binding : undefined,
    );
    if (app) {
      if (!mobile || !mac) return reply(failure, 401, clear);
      stage = "возврат в приложение";
      const ticket = await mobile.issue(mac, app);
      return reply("", 302, {
        ...clear,
        Location: "com.noctwave.login://callback?" +
          new URLSearchParams({ code: ticket, state: app }),
      });
    }
    return reply(
      "Noctwave · Telegram подтвердил вход.\nЭто проверка. Аккаунт не создан. Вкладку можно закрыть.",
      200,
      clear,
    );
  } catch {
    return reply(`Ошибка на этапе «${stage}». ${failure}`, 401, clear);
  }
}
