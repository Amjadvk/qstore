// GET /counts - every app's click count, as {"<app-id>": <n>}.
//
// The store renders `seed + this`, where the seed lives in the registry and is
// committed. That split means the displayed figure survives this namespace
// being emptied, and the starting numbers stay editable in git.
//
// The page treats a failure here as "no numbers", not as an error, so the store
// works normally if this is unreachable.

export async function onRequestGet({ env }) {
  const listed = await env.COUNTS.list({ prefix: "clicks:" });

  const entries = await Promise.all(
    listed.keys.map(async (k) => {
      const n = parseInt((await env.COUNTS.get(k.name)) || "0", 10) || 0;
      return [k.name.slice("clicks:".length), n];
    })
  );

  const out = {};
  for (const [app, n] of entries) out[app] = n;

  return new Response(JSON.stringify(out), {
    headers: {
      "content-type": "application/json",
      "cache-control": "no-store",
      // The native app reads this too, and it is public data either way.
      "access-control-allow-origin": "*",
    },
  });
}
