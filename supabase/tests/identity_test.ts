import { base64url, generateKeyPair, SignJWT } from "npm:jose@6.3.1";
import { PGlite } from "npm:@electric-sql/pglite@0.6.4";
import {
  hash,
  mobileAction,
  type Rpc,
  ticket,
} from "../functions/community-auth/mobile.ts";
import { random } from "../functions/community-auth/login.ts";
import {
  issuer,
  verifyTelegram,
} from "../functions/community-auth/identity.ts";

function check(ok: unknown) {
  if (!ok) throw new Error("Identity invariant failed");
}

async function mustReject(operation: Promise<unknown>) {
  try {
    await operation;
  } catch {
    return;
  }
  throw new Error("Unexpected acceptance");
}

Deno.test("verified Telegram login → pseudonym → private account, no profile import", async () => {
  const { publicKey, privateKey } = await generateKeyPair("RS256");
  const keys = async () => publicKey;
  const binding = {
    project: "local-test",
    key: base64url.encode(crypto.getRandomValues(new Uint8Array(32))),
  };
  const token = (subject: string, name: string, client = "local") =>
    new SignJWT({
      nonce: "once",
      name,
      preferred_username: name,
      id: "external-id",
      picture: "https://example.test/secret-photo",
      phone_number: "private-phone",
    }).setProtectedHeader({ alg: "RS256" }).setIssuedAt().setExpirationTime(
      "2m",
    )
      .setIssuer(issuer).setAudience(client).setSubject(subject).sign(
        privateKey,
      );

  const first = await token("external-subject", "private-name");
  const changed = await token("external-subject", "new-private-name");
  const other = await token("different-subject", "private-name");
  const mac = await verifyTelegram(first, keys, "local", "once", binding);
  const same = await verifyTelegram(changed, keys, "local", "once", binding);
  const second = await verifyTelegram(other, keys, "local", "once", binding);
  if (!mac || !same || !second) throw new Error("Missing binding");
  check(mac.length === 32 && mac.toString() === same.toString());
  check(mac.toString() !== second.toString());
  check(await verifyTelegram(first, keys, "local", "once") === null);
  await mustReject(verifyTelegram(first, keys, "local", "different", binding));
  await mustReject(
    verifyTelegram(first, keys, "local", "once", { ...binding, key: "YQ" }),
  );
  for (
    const alternative of [
      { ...binding, project: "other" },
      {
        ...binding,
        key: base64url.encode(crypto.getRandomValues(new Uint8Array(32))),
      },
    ]
  ) {
    const result = await verifyTelegram(
      first,
      keys,
      "local",
      "once",
      alternative,
    );
    check(result && result.toString() !== mac.toString());
  }
  const alternateClient = await token(
    "external-subject",
    "private-name",
    "other",
  );
  const alternateMac = await verifyTelegram(
    alternateClient,
    keys,
    "other",
    "once",
    binding,
  );
  check(alternateMac && alternateMac.toString() !== mac.toString());

  const db = new PGlite();
  try {
    await db.exec(
      "create role anon; create role authenticated; create role service_role;",
    );
    const folder = new URL("../migrations/", import.meta.url);
    const files: string[] = [];
    for await (const file of Deno.readDir(folder)) {
      if (file.name.endsWith(".sql")) files.push(file.name);
    }
    for (const file of files.sort()) {
      await db.exec(await Deno.readTextFile(new URL(file, folder)));
    }
    const resolve = async (value: Uint8Array, nick: string | null = null) =>
      (await db.query<{ account: string | null }>(
        "select community.resolve_identity_v1($1::bytea,$2::text) as account",
        [value, nick],
      )).rows[0].account;
    for (const role of ["anon", "authenticated"]) {
      await db.exec("set role " + role);
      await mustReject(resolve(mac, "Anyone"));
      await db.exec("reset role");
    }
    check(await resolve(mac) === null);
    await mustReject(resolve(mac.slice(1), "Guest"));
    await mustReject(resolve(mac, "AdMin"));
    const account = await resolve(mac, "Moon_7");
    check(account && account === await resolve(same));
    check(account === await resolve(same, "UnwantedChange"));
    await mustReject(resolve(second, "moon_7"));
    check(await resolve(second) === null);
    const rows = (await db.query<{ nick: string; public_id: string }>(
      `select a.*, i.*, p.* from community.accounts a
      left join community.identities i on i.account_id=a.id
      left join community.profiles p on p.account_id=a.id`,
    )).rows;
    check(
      rows.length === 1 && rows[0].nick === "Moon_7" &&
        rows[0].public_id !== account,
    );
    for (
      const value of [
        "external-",
        "private-",
        "secret-photo",
        first,
        binding.key,
      ]
    ) {
      check(!JSON.stringify(rows).includes(value));
    }
    await db.exec("update community.accounts set blocked=true");
    await mustReject(resolve(same, "Fresh"));
    await db.exec("delete from community.accounts");
    check(await resolve(mac) === null);
    await db.exec(
      await Deno.readTextFile(new URL("./community.sql", import.meta.url)),
    );
    const rpc: Rpc = async (op, args, tokenHash) => {
      const r = await db.query<{ result: Record<string, unknown> }>(
        "select public.community_action($1,$2::jsonb,$3) as result",
        [op, JSON.stringify(args), tokenHash],
      );
      return r.rows[0].result;
    };
    const call = async (op: string, data: object, session = "") => {
      const res = await mobileAction(
        new Request("https://example.test/" + op, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "x-community-session": session,
          },
          body: JSON.stringify(data),
        }),
        rpc,
      );
      const value = await res.json();
      if (res.status >= 500) throw new Error("failed " + op);
      return value;
    };
    await db.exec("set role anon");
    await mustReject(rpc("ticket", {}, null));
    await db.exec("set role service_role");
    const login = async (m: Uint8Array, nick: string) => {
      const verifier = random();
      const code = await ticket(rpc, m, await hash(verifier));
      check(
        (await call("finish", { code, verifier: random() })).error ===
          "expired",
      );
      check((await call("finish", { code, verifier })).signup);
      const { token } = await call("finish", { code, verifier, nick });
      check(
        token && (await call("finish", { code, verifier })).error === "expired",
      );
      return token;
    };
    const a = await login(mac, "Moon_7"), b = await login(second, "Blue_7");
    const post = {
      title: "Demo",
      request_id: crypto.randomUUID(),
      duration_ms: 1000,
      tracks: 1,
      version: 1,
      body: btoa(String.fromCharCode(0, 0, 0, 20, 144, 1, 0, 40, 88, 2, 0, 0)),
    };
    check(
      (await call("publish", { ...post, body: "AAAAFA==" }, a)).error ===
        "invalid",
    );
    const { id } = await call("publish", post, a);
    check(id && (await call("publish", post, a)).id === id);
    check((await call("mine", {}, a)).items[0].status === "pending");
    check((await call("vote", { id, value: 1 }, b)).error === "missing");
    await db.exec(
      "reset role; update community.rhythms set status='published',published_at=now(); set role service_role;",
    );
    check((await call("vote", { id, value: 1 }, a)).error === "missing");
    check((await call("withdraw", { id }, b)).error === "missing");
    check((await call("vote", { id, value: 1 }, b)).likes === 1);
    const down = await call("vote", { id, value: -1 }, b);
    check(down.likes === 0 && down.dislikes === 1);
    check((await call("votes", { ids: [id] }, b)).votes[id] === -1);
    check((await call("vote", { id, value: 0 }, b)).dislikes === 0);
    check((await call("report", { id, reason: "spam" }, b)).ok);
    check((await call("report", { id, reason: "spam" }, b)).ok);
    check((await call("withdraw", { id }, a)).ok);
    check((await call("vote", { id, value: 1 }, b)).error === "missing");
    check((await call("logout", {}, b)).ok);
    check((await call("mine", {}, b)).error === "expired");
    await db.exec("reset role");
    await db.exec(
      await Deno.readTextFile(new URL("../moderation.sql", import.meta.url)),
    );
    check(
      (await db.query("select * from community.reports")).rows.length === 1,
    );
    check((await call("delete_account", {}, a)).error === "confirmation");
    const verifier = random();
    const foreign = await ticket(rpc, second, await hash(verifier));
    check(
      (await call("delete_account", { code: foreign, verifier }, a)).error ===
        "confirmation",
    );
    const code = await ticket(rpc, mac, await hash(verifier));
    check(
      (await call("delete_account", { code, verifier }, a)).ok &&
        await resolve(mac) === null,
    );
  } finally {
    await db.close();
  }
});
