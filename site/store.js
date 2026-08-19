/* QStore front end. No dependencies, no external requests.
   Everything renders from catalog.json, which qstore regenerates on publish. */

(function () {
  "use strict";

  var state = { apps: [], category: "All", query: "", clientAppId: "", counts: {} };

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

  // Release notes and descriptions are written as Markdown - people paste them
  // straight out of a CHANGELOG.md, bullets and all. Stored faithfully, they were
  // then printed raw, so "- Fixed the thing" appeared with its hyphen inside a
  // run-on block. This renders the small subset those files actually use:
  // headings, bullets, paragraphs and bold.
  function richText(value) {
    var lines = text(value).split("\n");
    var html = "";
    var list = [];

    function closeList() {
      if (list.length) {
        html += "<ul>" + list.join("") + "</ul>";
        list = [];
      }
    }

    var para = [];
    function closePara() {
      if (para.length) {
        html += "<p>" + para.join("<br>") + "</p>";
        para = [];
      }
    }

    lines.forEach(function (raw) {
      var line = raw.trim();
      if (!line) { closeList(); closePara(); return; }

      var heading = line.match(/^#{1,6}\s+(.*)$/);
      if (heading) {
        closeList(); closePara();
        html += "<p class=\"notes-head\">" + inline(heading[1]) + "</p>";
        return;
      }

      // "- x", "* x", "• x", and the hyphen-with-no-space people also write.
      var bullet = line.match(/^[-*\u2022]\s*(.*)$/);
      if (bullet && bullet[1]) {
        closePara();
        list.push("<li>" + inline(bullet[1]) + "</li>");
        return;
      }

      closeList();
      para.push(inline(line));
    });

    closeList(); closePara();
    return html;
  }

  function inline(value) {
    return escapeHtml(value)
      .replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>")
      .replace(/`([^`]+)`/g, "<code>$1</code>");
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
    var visible = state.apps.filter(matches).filter(function (a) {
      // The client is the way in, shown as its own strip above. Listing it here
      // too put the front door in the same rank as the rooms behind it.
      return a.id !== state.clientAppId;
    });
    els.grid.innerHTML = visible.map(function (app) {
      return '<button class="card" role="listitem" data-id="' + escapeHtml(app.id) + '">' +
        iconMarkup(app, 54) +
        '<div class="card-body">' +
          '<h3 class="card-name">' + escapeHtml(app.name) + "</h3>" +
          '<p class="card-tagline">' + escapeHtml(app.tagline || app.description || "") + "</p>" +
          '<p class="card-meta">' +
            '<span class="tag">' + escapeHtml(app.category) + "</span>" +
            "<span>v" + escapeHtml(app.latest.version) + "</span>" +
            // Downloads rather than size. The row wraps at four items and looked
            // broken, and on an internal store where everything is a few MB the
            // byte count is the least interesting thing here - it stays in
            // Details. No icon: a download glyph on a card reads as a button.
            (downloadsFor(app)
              ? "<span>" + downloadLabel(downloadsFor(app)) + "</span>"
              : "<span>" + escapeHtml(app.latest.sizeHuman || "") + "</span>") +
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
    var isClient = app.id === state.clientAppId;

    var facts = [
      ["Version", escapeHtml(latest.version) + " (" + escapeHtml(String(latest.build)) + ")"],
      ["Size", escapeHtml(latest.sizeHuman || "")],
      ["Updated", escapeHtml(formatDate(latest.date))],
      ["Published by", escapeHtml(app.author || latest.publishedBy || "-")]
    ];
    if (latest.minimumSystemVersion) {
      facts.push(["Requires", "macOS " + escapeHtml(latest.minimumSystemVersion) + "+"]);
    }
    if (downloadsFor(app)) {
      facts.push(["Downloads", formatCount(downloadsFor(app))]);
    }

    var history = app.releases.map(function (r) {
      return '<div class="history-item">' +
        "<h4>" + escapeHtml(r.version) + "</h4>" +
        "<time>" + escapeHtml(formatDate(r.date)) +
          (r.publishedBy ? " &middot; " + escapeHtml(r.publishedBy) : "") +
        "</time>" +
        (r.notes ? '<div class="notes">' + richText(r.notes) + "</div>" : "") +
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
        // The client cannot be installed by the client. Offering the one-click
        // button on its own page is a dead end for exactly the person who needs
        // it most, so this page leads with the command instead.
        (isClient
          ? '<div class="install">' +
              '<code>' + escapeHtml(app.installCommand) + "</code>" +
              '<button id="copy-cmd">Copy</button>' +
            "</div>" +
            '<p class="hint">Paste into Terminal. This is the one app you ' +
              "install this way &mdash; once it is on your Mac, everything else " +
              "in the store is a single click. " +
              '<a href="#" class="why-link">Why a command?</a></p>'
          : '<a class="btn btn-primary btn-install" href="qstore://install/' +
              encodeURIComponent(app.id) + '">' +
              '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" ' +
                'stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">' +
                '<path d="M12 3v12M7 11l5 5 5-5M5 21h14"></path></svg>' +
              "Install" +
            "</a>" +
            '<p class="hint">One click, using the QStore app. Do not have it ' +
              'yet? <a href="#" class="get-client">Get QStore for Mac</a>.</p>' +

            '<details class="alt">' +
              "<summary>Or install from Terminal</summary>" +
              '<div class="install">' +
                '<code>' + escapeHtml(app.installCommand) + "</code>" +
                '<button id="copy-cmd">Copy</button>' +
              "</div>" +
              '<p class="hint">Verifies the download against its checksum and ' +
                "installs with no Privacy &amp; Security detour. " +
                '<a href="#" class="why-link">Why?</a></p>' +
            "</details>") +
      "</div>" +

      // Skip About when it is just the tagline again - that is how the page
      // looked before descriptions became a separate field.
      (app.description && app.description.trim() !== (app.tagline || "").trim()
        ? '<div class="detail-section"><h3>About</h3>' +
          richText(app.description) + "</div>"
        : "") +

      '<div class="detail-section">' +
        "<h3>Details</h3>" +
        '<dl class="facts">' + facts.map(function (f) {
          return '<div class="fact"><dt>' + f[0] + "</dt><dd>" + f[1] + "</dd></div>";
        }).join("") + "</dl>" +
      "</div>" +

      // No raw .zip and no mailto. The zip was the one route that landed people
      // in Privacy & Security, and offering it undercut the QStore app that
      // exists to avoid exactly that; the author's name is already on this page
      // and colleagues reach each other on chat, not through a store button.
      (app.repository
        ? '<div class="detail-section">' +
            '<div class="row">' +
              '<a class="btn" href="' + escapeHtml(app.repository) +
                '" target="_blank" rel="noopener">Source</a>' +
            "</div>" +
          "</div>"
        : "") +

      '<div class="detail-section">' +
        "<h3>Version history</h3>" +
        '<div class="history">' + history + "</div>" +
      "</div>";

    var getClient = els.detailBody.querySelector(".get-client");
    if (getClient) {
      getClient.addEventListener("click", function (e) {
        e.preventDefault();
        // The client is itself an app in the catalog, so just open its page.
        if (state.apps.some(function (a) { return a.id === "qstore"; })) {
          openDetail("qstore");
        } else {
          window.location.href = "#qstore";
        }
      });
    }

    // Copying the install command is not counted - a copy is not a download,
    // and the QStore app counts the install it actually performs.
    els.detailBody.querySelectorAll(".btn-install").forEach(function (btn) {
      btn.addEventListener("click", function () { countClick(app.id); });
    });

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

  function bumpVersion(v) {
    var parts = String(v || "").split(".");
    for (var i = parts.length - 1; i >= 0; i--) {
      var digits = parts[i].replace(/\D/g, "");
      if (digits) {
        parts[i] = parts[i].replace(digits, String(parseInt(digits, 10) + 1));
        return parts.join(".");
      }
    }
    return v;
  }

  function renderSubmit(store) {
    var repoUrl = (store.repository || "").replace(/\/$/, "");
    var releasable = store.releasable || [];
    var repoSlug = repoUrl.replace(/^https?:\/\/github\.com\//, "");
    var repoOwner = repoSlug.split("/")[0] || "the maintainer";

    var firstApp = state.apps.filter(function (a) {
      return a.id === releasable[0];
    })[0];
    var nextVersionExample = firstApp
      ? bumpVersion(firstApp.latest.version) : "";
    var cloneUrl = repoUrl
      ? repoUrl + ".git"
      : "<ask the maintainer for the QStore repo URL>";

    // Split by whether the reader has ever set this up. Previously the one
    // command came first and the prerequisites came after it, so you only
    // learned there was setup once you had already tried and failed.
    document.getElementById("submit-body").innerHTML =
      "<h2>Publish your app to " + escapeHtml(store.name) + "</h2>" +
      "<p>Built a Mac app the rest of us should have? Here is how to get it " +
      "listed. Pick whichever describes you.</p>" +

      '<div class="tabs" role="tablist">' +
        '<button class="tab" role="tab" id="tab-new" aria-controls="panel-new" ' +
          'aria-selected="true">' +
          "<strong>I have never done this</strong>" +
          "<span>4 steps, about 5 minutes</span>" +
        "</button>" +
        '<button class="tab" role="tab" id="tab-ready" aria-controls="panel-ready" ' +
          'aria-selected="false">' +
          "<strong>I am already set up</strong>" +
          "<span>1 command</span>" +
        "</button>" +
      "</div>" +

      // ---------------------------------------------------------- first time
      '<div class="tabpanel" id="panel-new" role="tabpanel" aria-labelledby="tab-new">' +

        // Access is the first thing that can stop you, and the error GitHub
        // gives for it is misleading, so it goes above the steps rather than
        // being discovered three commands in.
        '<div class="callout callout-warn">' +
          "<strong>First: you need access to the store repo.</strong> It is " +
          "private, so ask " + escapeHtml(repoOwner) + " to add you as a " +
          "collaborator before you start." +
          '<br><span class="muted">Without access, step 3 fails with ' +
          "<code>Repository not found</code> &mdash; GitHub says that instead of " +
          "&ldquo;no access&rdquo;, so it looks like a typo when it is not.</span>" +
        "</div>" +

        '<div class="callout callout-hero">' +
          "<strong>Did you build your app with Claude?</strong> Then let Claude " +
          "do this part too. Copy the prompt below, paste it into Claude in your " +
          "app's project, and it will make the app publishable and publish it." +
          '<br><br><button class="btn btn-primary" id="copy-prompt">' +
            "Copy the prompt for Claude</button>" +
          '<span class="prompt-status" id="prompt-status"></span>' +
          '<br><span class="muted">It carries this store\u2019s real settings, so ' +
          "nothing has to be guessed. You still need repo access below.</span>" +
        "</div>" +

        "<p>Prefer to do it yourself? These four, once on this Mac.</p>" +

        '<h3 class="step-head"><span class="step-num">1</span>' +
          "Install two tools</h3>" +
        '<pre class="cmd"><code>brew install gh\n' +
        "python3 -m pip install --user cryptography</code></pre>" +
        '<p class="muted">No Homebrew yet? Get it from ' +
        "<code>brew.sh</code> first. <code>gh</code> is GitHub's command line " +
        "tool; <code>cryptography</code> is what signs your app.</p>" +

        '<h3 class="step-head"><span class="step-num">2</span>' +
          "Sign in to GitHub</h3>" +
        '<pre class="cmd"><code>gh auth login</code></pre>' +
        '<p class="muted">Choose <strong>GitHub.com</strong>, then ' +
        "<strong>HTTPS</strong>, and let it authenticate in your browser. The " +
        "store repo is private, so cloning it does not work until you have " +
        "done this.</p>" +

        '<h3 class="step-head"><span class="step-num">3</span>' +
          "Download the store</h3>" +
        '<pre class="cmd"><code>gh repo clone ' + escapeHtml(repoSlug || "OWNER/qstore") +
        "\ncd qstore</code></pre>" +
        '<p class="muted">Using <code>gh</code> rather than <code>git</code> ' +
        "here means it uses the sign-in from step 2. This folder is where you " +
        "publish from &mdash; keep it, you will come back to it for every " +
        "release.</p>" +

        '<h3 class="step-head"><span class="step-num">4</span>' +
          "Say who you are</h3>" +
        '<pre class="cmd"><code>git config --global user.name "Your Name"\n' +
        'git config --global user.email "you@qburst.com"</code></pre>' +
        '<p class="muted">This is the name shown next to your app in the store. ' +
        "There is <strong>no account to create and no password</strong> beyond " +
        "the GitHub sign-in above, and you do <strong>not</strong> need the " +
        "store's signing key &mdash; releases are signed automatically after you " +
        "push.</p>" +

        '<p class="done-note">That is the setup done. Now open ' +
        '<button class="linklike" data-goto="ready">' +
        "&ldquo;I am already set up&rdquo;</button> above and publish.</p>" +
      "</div>" +

      // -------------------------------------------------------- already set up
      '<div class="tabpanel" id="panel-ready" role="tabpanel" ' +
        'aria-labelledby="tab-ready" hidden>' +

        // First-time publishing goes first: that is what someone opening
        // "Publish an app" is usually here to do.
        "<h3>Adding an app for the first time</h3>" +
        "<p>Point it at your built <code>.app</code>:</p>" +

        '<pre class="cmd cmd-hero"><code>./bin/qstore ship ~/Desktop/MyApp.app' +
        "</code></pre>" +

        '<div class="callout callout-tip">' +
          "<strong>Tip: don\u2019t type the path.</strong> Type " +
          "<code>./bin/qstore ship</code>, then <strong>press the space bar</strong>, " +
          "then drag your <code>.app</code> from Finder onto the Terminal " +
          "window." +
          '<br><span class="muted">Dragging does not add that space itself, and ' +
          "without it you get an error.</span>" +
        "</div>" +

        "<p>It asks two things &mdash; what the app does, and a category &mdash; " +
        "then packages, signs, credits you and publishes it. Your app is live " +
        "straight away, usually within a minute.</p>" +

        '<div class="callout">' +
          "<strong>It checks your app first.</strong> Before anything is " +
          "published it verifies the things that quietly break a release &mdash; " +
          "signing, the update counter, embedded frameworks, and whether the app " +
          "actually opens from a fresh copy. If something is wrong it refuses to " +
          "publish and tells you what to fix." +
          '<br><span class="muted">You can run it on its own any time: ' +
          "<code>./bin/qstore check ~/path/to/My App.app</code></span>" +
        "</div>" +

        "<h3>Releasing a new version later</h3>" +
        "<p>Once an app is in the store, updating it is one command &mdash; and " +
        "there is nothing to fill in:</p>" +

        '<pre class="cmd"><code>./bin/qstore release</code></pre>' +

        '<p class="muted">It lists your apps, you pick one by number, and it ' +
        "builds and publishes it. The next version number is chosen for you.</p>" +

        '<div class="callout">' +
          "<strong>No version numbers to look up, nothing to edit by hand, no " +
          "approval step.</strong> That is the whole update process." +
        "</div>" +

        '<p class="muted">If anything goes wrong, do not read the terminal ' +
        "output &mdash; copy it, and paste it into Claude in your app's project " +
        "along with " +
        '<button class="linklike" id="copy-prompt-2">this prompt</button>. ' +
        "It knows how this store works and will fix the app.</p>" +

        '<p class="muted">Release notes come from a <code>CHANGELOG.md</code> next ' +
        "to your app if you keep one; otherwise it asks. Store copy comes from a " +
        "<code>STORE.md</code> the same way.</p>" +
      "</div>";

    // Tab wiring, including the inline link from the end of the setup panel.
    function selectTab(which) {
      ["new", "ready"].forEach(function (name) {
        var on = name === which;
        document.getElementById("tab-" + name)
          .setAttribute("aria-selected", String(on));
        document.getElementById("panel-" + name).hidden = !on;
      });
      els.submit.scrollTop = 0;
    }
    document.getElementById("tab-new")
      .addEventListener("click", function () { selectTab("new"); });
    document.getElementById("tab-ready")
      .addEventListener("click", function () { selectTab("ready"); });
    ["copy-prompt", "copy-prompt-2"].forEach(function (id) {
      var button = document.getElementById(id);
      if (!button) return;
      button.addEventListener("click", function () {
        // Fetched rather than embedded: it is generated at build time with the
        // store's real repo, key and appcast URL in it.
        fetch("setup-prompt.txt?t=" + Date.now())
          .then(function (r) { return r.text(); })
          .then(function (text) { return navigator.clipboard.writeText(text); })
          .then(function () {
            var status = document.getElementById("prompt-status");
            if (status) { status.textContent = "Copied"; }
            var was = button.textContent;
            button.textContent = "Copied \u2014 paste it into Claude";
            setTimeout(function () { button.textContent = was; }, 2600);
          })
          .catch(function () {
            var status = document.getElementById("prompt-status");
            if (status) { status.textContent = "Could not copy"; }
          });
      });
    });

    var goto = document.querySelector("[data-goto]");
    if (goto) {
      goto.addEventListener("click", function () { selectTab("ready"); });
    }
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

  // -------------------------------------------------------------- downloads

  // Two halves added together: a seed committed in the registry, covering the
  // downloads that happened before there was a counter, plus the live count of
  // button presses since. Either half can be missing.
  function downloadsFor(app) {
    return (app.downloadSeed || 0) + (state.counts[app.id] || 0);
  }

  function formatCount(n) {
    return n >= 1000 ? (n / 1000).toFixed(1).replace(/\.0$/, "") + "k" : String(n);
  }

  function downloadLabel(n) {
    return n === 1 ? "1 download" : formatCount(n) + " downloads";
  }

  // Fire-and-forget. A count that fails to record is not worth telling anyone
  // about, and must never get between someone and the app they came for - so
  // this neither blocks the click nor reports a failure.
  function countClick(id) {
    state.counts[id] = (state.counts[id] || 0) + 1;   // optimistic: KV's list
    renderGrid();                                     // lags a write by ~15s
    try {
      fetch("count/" + encodeURIComponent(id), {
        method: "POST", keepalive: true
      }).catch(function () {});
    } catch (e) { /* ignore */ }
  }

  function loadCounts() {
    fetch("counts?t=" + Date.now(), { cache: "no-store" })
      .then(function (r) { return r.ok ? r.json() : {}; })
      .then(function (counts) {
        state.counts = counts || {};
        renderGrid();
      })
      .catch(function () { /* no numbers, rather than a broken store */ });
  }

  // ------------------------------------------------------------ get started

  // Dismissed rather than detected: a web page cannot see whether QStore is
  // already on the Mac reading it, so the honest options are to nag everyone
  // forever or let people say they have it. This says it once and remembers.
  var DISMISS_KEY = "qstore.getStarted.dismissed";

  function renderGetStarted() {
    var section = document.getElementById("get-started");
    if (!section) return;

    var client = state.apps.filter(function (a) {
      return a.id === state.clientAppId;
    })[0];
    if (!client) return;

    var dismissed;
    try { dismissed = localStorage.getItem(DISMISS_KEY) === "1"; } catch (e) { dismissed = false; }
    if (dismissed) return;

    document.getElementById("get-started-title").textContent =
      "Start with " + client.name + " for Mac";
    document.getElementById("get-started-cmd").textContent = client.installCommand;
    section.hidden = false;

    var copy = document.getElementById("get-started-copy");
    copy.addEventListener("click", function () {
      navigator.clipboard.writeText(client.installCommand).then(function () {
        copy.textContent = "Copied — paste into Terminal";
        setTimeout(function () { copy.textContent = "Copy"; }, 2600);
      });
    });

    document.getElementById("get-started-dismiss")
      .addEventListener("click", function () {
        try { localStorage.setItem(DISMISS_KEY, "1"); } catch (e) { /* private mode */ }
        section.hidden = true;
      });

    document.getElementById("get-started-title")
      .addEventListener("click", function () { openDetail(client.id); });
  }

  // ----------------------------------------------------------- build stamp

  // When this copy of the store was built. Cloudflare's edge and its production
  // alias both lag a publish by a few minutes, so without this a fresh publish
  // and a cached page are indistinguishable - you refresh, see nothing new, and
  // cannot tell whether the store is stale or the publish failed.
  function renderStamp(iso) {
    var el = document.getElementById("build-stamp");
    if (!el || !iso) return;
    var t = new Date(iso);
    if (isNaN(t)) return;
    el.textContent = "Updated " + ago(t);
    el.title = t.toLocaleString();   // exact time on hover
    el.hidden = false;
  }

  function ago(then) {
    var secs = (Date.now() - then.getTime()) / 1000;
    if (secs < 90) return "just now";
    var steps = [
      [60, "minute"], [60, "hour"], [24, "day"], [7, "week"]
    ];
    var n = secs, unit = "second";
    for (var i = 0; i < steps.length; i++) {
      if (n < steps[i][0]) break;
      n = n / steps[i][0];
      unit = steps[i][1];
    }
    n = Math.round(n);
    return n + " " + unit + (n === 1 ? "" : "s") + " ago";
  }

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
      state.clientAppId = catalog.store.clientAppId || "";

      document.title = catalog.store.name;
      document.getElementById("store-name").textContent = catalog.store.name;
      document.getElementById("store-tagline").textContent = catalog.store.tagline || "";
      document.getElementById("org-name").textContent =
        catalog.store.signedByLabel || catalog.store.organization || "us";
      renderCategories();
      renderGrid();
      renderSubmit(catalog.store);
      renderStamp(catalog.generated);
      renderGetStarted();
      loadCounts();

      if (location.hash) openDetail(location.hash.slice(1));
    })
    .catch(function (err) {
      els.empty.hidden = false;
      els.empty.textContent =
        "Could not load the catalog (" + err.message + "). " +
        "If you opened this file directly, serve it over HTTP instead: ./bin/qstore serve";
    });
})();
