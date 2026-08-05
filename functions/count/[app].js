// POST /count/<app-id> - someone pressed a download button.
//
// Deliberately dumb. There is no identity, no deduplication and no attempt to
// tell a real install from a retry: this counts button presses, which is what
// the store displays it as. Anything smarter needs a per-machine id, and the
// number is not worth that.
//
// Sparkle never calls this, so updates cannot inflate the count - an update is
// a background download with no button involved.

const ID = /^[a-z0-9][a-z0-9-]{0,63}$/;

export async function onRequestPost({ params, env }) {
  const app = String(params.app || "").toLowerCase();
  if (!ID.test(app)) return json({ error: "bad app id" }, 400);

  const key = "clicks:" + app;

  // Read-modify-write, which is not atomic in KV: two clicks landing in the
  // same instant can lose one. For a team-sized store that is cheaper than
  // being correct, and undercounting by one is invisible here.
  const current = parseInt((await env.COUNTS.get(key)) || "0", 10) || 0;
  const next = current + 1;
  await env.COUNTS.put(key, String(next));

  return json({ app, count: next });
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json",
      // Never cache a counter.
      "cache-control": "no-store",
    },
  });
}
