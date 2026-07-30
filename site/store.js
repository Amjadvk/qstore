/* QStore front end. No dependencies, no external requests.
   Everything renders from catalog.json, which qstore regenerates on publish. */

(function () {
  "use strict";

  var state = { apps: [], category: "All", query: "" };

  var els = {
    grid: document.getElementById("grid"),
    empty: document.getElementById("empty"),
    search: document.getElementById("search"),
    bar: document.getElementById("category-bar"),
    detail: document.getElementById("detail"),
    detailBody: document.getElementById("detail-body"),
    why: document.getElementById("why"),
    submit: document.getElementById("submit")
  };

  // ---------------------------------------------------------------- helpers

  function text(value) {
    return String(value == null ? "" : value);
  }

  // Everything user-authored goes through this. Release notes and descriptions
  // come from whoever published the app, so they are treated as untrusted.
  function escapeHtml(value) {
    return text(value).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  function paragraphs(value) {
    var blocks = text(value).split(/\n\s*\n/).filter(function (b) { return b.trim(); });
    if (!blocks.length) return "";
    return blocks.map(function (b) {
      return "<p>" + escapeHtml(b.trim()).replace(/\n/g, "<br>") + "</p>";
    }).join("");
  }

  function formatDate(iso) {
    var d = new Date(iso);
    if (isNaN(d)) return text(iso);
    return d.toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" });
  }

  // Stable per-app hue so an app without an icon still looks deliberate.
  function hueFor(id) {
    var h = 0;
    for (var i = 0; i < id.length; i++) h = (h * 31 + id.charCodeAt(i)) % 360;
    return h;
  }

  function iconMarkup(app, size) {
    var initials = text(app.name).split(/\s+/).slice(0, 2)
      .map(function (w) { return w.charAt(0); }).join("").toUpperCase() || "?";
    if (app.icon) {
      return '<div class="icon"><img src="' + escapeHtml(app.icon) +
        '" alt="" width="' + size + '" height="' + size + '" loading="lazy"></div>';
    }
    // Placeholders stay inside a narrow crimson-to-scarlet band so a grid of
    // icon-less apps reads as one store alongside the red mark. Real .app icons
    // override this entirely.
    var h = (350 + (hueFor(app.id) % 20)) % 360;
    var l = 42 + (hueFor(app.id + "l") % 10);
    var bg = "linear-gradient(150deg, hsl(" + h + " 68% " + l + "%), hsl(" +
      ((h + 348) % 360) + " 62% " + (l - 11) + "%))";
    return '<div class="icon" style="background:' + bg + '">' + escapeHtml(initials) + "</div>";
  }

  // ----------------------------------------------------------------- render

  function matches(app) {
    if (state.category !== "All" && app.category !== state.category) return false;
    if (!state.query) return true;
    var q = state.query.toLowerCase();
    return [app.name, app.tagline, app.description, app.author, app.category]
      .some(function (f) { return text(f).toLowerCase().indexOf(q) !== -1; });
  }

  function renderGrid() {
    var visible = state.apps.filter(matches);
    els.grid.innerHTML = visible.map(function (app) {
      return '<button class="card" role="listitem" data-id="' + escapeHtml(app.id) + '">' +
        iconMarkup(app, 54) +
        '<div class="card-body">' +
          '<h3 class="card-name">' + escapeHtml(app.name) + "</h3>" +
          '<p class="card-tagline">' + escapeHtml(app.tagline || app.description || "") + "</p>" +
          '<p class="card-meta">' +
            '<span class="tag">' + escapeHtml(app.category) + "</span>" +
            "<span>v" + escapeHtml(app.latest.version) + "</span>" +
            "<span>" + escapeHtml(app.latest.sizeHuman || "") + "</span>" +
          "</p>" +
        "</div>" +
      "</button>";
    }).join("");

    Array.prototype.forEach.call(els.grid.children, function (card, i) {
      card.style.animationDelay = Math.min(i, 11) * 40 + "ms";
    });

    els.empty.hidden = visible.length > 0;
    if (!visible.length) {
      els.empty.textContent = state.query
        ? 'No apps match "' + state.query + '".'
        : "No apps in this category yet.";
    }
  }

  function renderCategories() {
    var present = {};
    state.apps.forEach(function (a) { present[a.category] = true; });
    var list = ["All"].concat(Object.keys(present).sort());
    els.bar.innerHTML = list.map(function (c) {
      return '<button class="chip" data-cat="' + escapeHtml(c) + '" aria-pressed="' +
        (c === state.category) + '">' + escapeHtml(c) + "</button>";
    }).join("");
  }

  // ----------------------------------------------------------------- detail

  function openDetail(id) {
    var app = state.apps.filter(function (a) { return a.id === id; })[0];
    if (!app) return;
    var latest = app.latest;

    var facts = [
      ["Version", escapeHtml(latest.version) + " (" + escapeHtml(String(latest.build)) + ")"],
      ["Size", escapeHtml(latest.sizeHuman || "")],
      ["Updated", escapeHtml(formatDate(latest.date))],
      ["Published by", escapeHtml(app.author || latest.publishedBy || "-")]
    ];
    if (latest.minimumSystemVersion) {
      facts.push(["Requires", "macOS " + escapeHtml(latest.minimumSystemVersion) + "+"]);
    }

    var history = app.releases.map(function (r) {
      return '<div class="history-item">' +
        "<h4>" + escapeHtml(r.version) + "</h4>" +
        "<time>" + escapeHtml(formatDate(r.date)) +
          (r.publishedBy ? " &middot; " + escapeHtml(r.publishedBy) : "") +
        "</time>" +
        (r.notes ? '<div class="notes">' + paragraphs(r.notes) + "</div>" : "") +
      "</div>";
    }).join("");

    els.detailBody.innerHTML =
      '<div class="detail-head">' +
        iconMarkup(app, 68) +
        "<div>" +
          "<h2>" + escapeHtml(app.name) + "</h2>" +
          '<p class="sub">' + escapeHtml(app.tagline || "") + "</p>" +
        "</div>" +
      "</div>" +

      '<div class="detail-section">' +
        "<h3>Install</h3>" +
        '<div class="install">' +
          "<code id="+'"cmd"'+">" + escapeHtml(app.installCommand) + "</code>" +
          '<button id="copy-cmd">Copy</button>' +
        "</div>" +
        '<p class="hint">Paste into Terminal. Installs cleanly with no ' +
          "Privacy &amp; Security detour, and verifies the download against its " +
          'checksum first. <a href="#" class="why-link">Why?</a></p>' +
      "</div>" +

      (app.description ? '<div class="detail-section"><h3>About</h3>' +
        paragraphs(app.description) + "</div>" : "") +

      '<div class="detail-section">' +
        "<h3>Details</h3>" +
        '<dl class="facts">' + facts.map(function (f) {
          return '<div class="fact"><dt>' + f[0] + "</dt><dd>" + f[1] + "</dd></div>";
        }).join("") + "</dl>" +
      "</div>" +

      '<div class="detail-section">' +
        '<div class="row">' +
          '<a class="btn btn-primary" href="' + escapeHtml(latest.url) + '" download>' +
            "Download .zip</a>" +
          (app.repository ? '<a class="btn" href="' + escapeHtml(app.repository) +
            '" target="_blank" rel="noopener">Source</a>' : "") +
          (app.authorEmail ? '<a class="btn" href="mailto:' + escapeHtml(app.authorEmail) +
            "?subject=" + encodeURIComponent(app.name) + '">Contact author</a>' : "") +
        "</div>" +
        '<p class="hint">The direct download is quarantined by your browser and will ' +
          "need one trip through System Settings. The install command above avoids " +
          "that.</p>" +
      "</div>" +

      '<div class="detail-section">' +
        "<h3>Version history</h3>" +
        '<div class="history">' + history + "</div>" +
      "</div>";

    var copy = document.getElementById("copy-cmd");
    copy.addEventListener("click", function () {
      navigator.clipboard.writeText(app.installCommand).then(function () {
        copy.textContent = "Copied";
        setTimeout(function () { copy.textContent = "Copy"; }, 1600);
      });
    });

    if (!els.detail.open) els.detail.showModal();
    els.detail.scrollTop = 0;
    if (location.hash.slice(1) !== id) history.replaceState(null, "", "#" + id);
  }

  // ------------------------------------------------------- publish flow

  function renderSubmit(store) {
    var repo = store.repository;
    var clone = repo
      ? "git clone " + repo.replace(/\/$/, "") + ".git && cd qstore"
      : "git clone <ask the maintainer for the QStore repo URL> && cd qstore";

    document.getElementById("submit-body").innerHTML =
      "<h2>Publish your app to " + escapeHtml(store.name) + "</h2>" +
      "<p>Point one command at your built <code>.app</code>. That is the whole " +
      "process.</p>" +

      '<pre class="cmd cmd-hero"><code>./bin/qstore ship ~/path/to/My\\ App.app' +
      "</code></pre>" +

      "<p>It reads the name and version out of your bundle, asks two questions " +
      "the first time (what it does, which category), packages and signs it, " +
      "credits you as the publisher, and opens a pull request. A maintainer " +
      "merges it and your app shows up here.</p>" +

      '<p class="muted">Shipping a new version later? Same command. It ' +
      "recognises the app and skips the questions.</p>" +

      '<h3 class="step-head"><span class="step-num">1</span>One-time setup</h3>' +
      '<pre class="cmd"><code>' + escapeHtml(clone) + "\n" +
      'git config --global user.name "Your Name"\n' +
      'git config --global user.email "you@qburst.com"</code></pre>' +
      '<p class="muted">Your git identity is how the store credits you &mdash; ' +
      "there is nothing to sign up for and no password to remember. You do " +
      "<strong>not</strong> need the signing key; a maintainer signs releases " +
      "when merging.</p>" +

      '<h3 class="step-head"><span class="step-num">2</span>Add in-app updates ' +
      "(worth ten minutes)</h3>" +
      "<p>Without them, every future version needs everyone to reinstall by " +
      "hand. With Sparkle, updates just arrive. About ten lines of Swift, no " +
      "Apple account &mdash; see <code>docs/SPARKLE.md</code>.</p>" +

      "<h3>Why a pull request and not an upload button?</h3>" +
      "<p>What you are shipping is a binary your colleagues will run on their " +
      "own Macs, and a person glancing at the diff is the real safeguard. The " +
      "signature only proves the file did not change after signing &mdash; it " +
      "says nothing about whether the app should be trusted.</p>" +
      "<p>It also keeps the signing key in one place instead of on every " +
      "contributor's laptop. Details in <code>docs/SUBMITTING.md</code>.</p>";
  }

  // ------------------------------------------------------------------ wire

  els.grid.addEventListener("click", function (e) {
    var card = e.target.closest(".card");
    if (card) openDetail(card.dataset.id);
  });

  els.bar.addEventListener("click", function (e) {
    var chip = e.target.closest(".chip");
    if (!chip) return;
    state.category = chip.dataset.cat;
    renderCategories();
    renderGrid();
  });

  els.search.addEventListener("input", function (e) {
    state.query = e.target.value.trim();
    renderGrid();
  });

  document.getElementById("detail-close").addEventListener("click", function () {
    els.detail.close();
  });
  els.detail.addEventListener("close", function () {
    if (location.hash) history.replaceState(null, "", location.pathname);
  });

  document.getElementById("submit-open").addEventListener("click", function () {
    els.submit.showModal();
  });
  document.getElementById("submit-close").addEventListener("click", function () {
    els.submit.close();
  });

  // Delegated: the trigger lives inside dialog content that is re-rendered.
  document.addEventListener("click", function (e) {
    var link = e.target.closest(".why-link");
    if (!link) return;
    e.preventDefault();
    if (els.detail.open) els.detail.close();
    els.why.showModal();
  });
  document.getElementById("why-close").addEventListener("click", function () {
    els.why.close();
  });

  // Clicking the dimmed backdrop closes the dialog. Gated on mousedown so the
  // very click that opened the dialog can never be mistaken for a backdrop
  // click once the dialog has appeared under the cursor.
  [els.detail, els.why, els.submit].forEach(function (d) {
    var downOnBackdrop = false;
    d.addEventListener("mousedown", function (e) { downOnBackdrop = e.target === d; });
    d.addEventListener("click", function (e) {
      if (downOnBackdrop && e.target === d) d.close();
      downOnBackdrop = false;
    });
  });

  document.addEventListener("keydown", function (e) {
    if (e.key === "/" && document.activeElement !== els.search) {
      e.preventDefault();
      els.search.focus();
    }
  });

  // ------------------------------------------------------------------ boot

  // Cache-busted deliberately. `cache: "no-cache"` alone is not enough in
  // practice - a stale catalog means a colleague publishes an app and nobody
  // sees it, which is the most confusing possible failure for this store.
  fetch("catalog.json?t=" + Date.now(), { cache: "no-store" })
    .then(function (r) {
      if (!r.ok) throw new Error("catalog.json returned " + r.status);
      return r.json();
    })
    .then(function (catalog) {
      state.apps = catalog.apps || [];

      document.title = catalog.store.name;
      document.getElementById("store-name").textContent = catalog.store.name;
      document.getElementById("store-tagline").textContent = catalog.store.tagline || "";
      document.getElementById("org-name").textContent =
        catalog.store.signedByLabel || catalog.store.organization || "us";
      renderCategories();
      renderGrid();
      renderSubmit(catalog.store);

      if (location.hash) openDetail(location.hash.slice(1));
    })
    .catch(function (err) {
      els.empty.hidden = false;
      els.empty.textContent =
        "Could not load the catalog (" + err.message + "). " +
        "If you opened this file directly, serve it over HTTP instead: ./bin/qstore serve";
    });
})();
