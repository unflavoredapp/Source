(function () {
  var GENRE_GROUPS = [
    { name: "Work", genres: ["Business", "Productivity", "Finance"] },
    { name: "Tools", genres: ["Developer Tools", "Utilities", "Reference", "Weather"] },
    { name: "Media", genres: ["Music", "Photo & Video", "Entertainment", "News", "Magazines & Newspapers", "Books", "Book"] },
    { name: "Social", genres: ["Social Networking"] },
    { name: "Life", genres: ["Lifestyle", "Sports", "Health & Fitness", "Travel", "Food & Drink", "Shopping", "Medical", "Education"] },
    { name: "Games", genres: ["Games"] }
  ];
  var OS_OPTIONS = [
    { id: "iphone", label: "iOS" },
    { id: "appletv", label: "tvOS" },
    { id: "visionos", label: "visionOS" },
    { id: "ipad", label: "iPadOS" },
    { id: "watchos", label: "watchOS" },
    { id: "testflight", label: "TestFlight" }
  ];
  var CATEGORY_SYMBOLS = {
    "Work": "M9 7V5h6v2M4 7h16v12H4zm0 5h16",
    "Tools": "M14.5 6.5a3.5 3.5 0 0 0-4.7 4.2L4 16.5 7.5 20l5.8-5.8a3.5 3.5 0 0 0 4.2-4.7l-2.2 2.2-1.8-1.8z",
    "Media": "M4 8h4l2-2h4l2 2h4v11H4zM12 16a3 3 0 1 0 0-6 3 3 0 0 0 0 6z",
    "Social": "M8 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zm8 0a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM3 19c0-3 2.5-5 5-5s5 2 5 5M11 19c.4-2.2 2.2-4 5-4s4.6 1.8 5 4",
    "Life": "M12 20s-7-4.4-7-9.2C5 8 6.8 6.4 9 6.4c1.3 0 2.4.6 3 1.6.6-1 1.7-1.6 3-1.6 2.2 0 4 1.6 4 4.4C19 15.6 12 20 12 20z",
    "Games": "M6 10h4M8 8v4M15 11h.01M17 13h.01M7 7h10a4 4 0 0 1 4 4v2a4 4 0 0 1-4 4H7a4 4 0 0 1-4-4v-2a4 4 0 0 1 4-4z",
    "Other": "M5 5h14v14H5z",
    "Entertainment": "M4 7h16v10H4zM9 17v2h6v-2",
    "Productivity": "M5 6h14v12H5zM8 10h8M8 14h5",
    "Business": "M9 7V5h6v2M4 7h16v12H4zm0 5h16",
    "Music": "M9 18a2 2 0 1 0 0-4 2 2 0 0 0 0 4zm8-2a2 2 0 1 0 0-4 2 2 0 0 0 0 4zM11 16V6l8-2v10",
    "Finance": "M4 16l5-5 4 3 7-8M4 19h16",
    "Education": "M3 10l9-4 9 4-9 4-9-4zm3 3v4c3 2 9 2 12 0v-4",
    "Photo & Video": "M4 8h4l2-2h4l2 2h4v11H4zM12 16a3 3 0 1 0 0-6 3 3 0 0 0 0 6z",
    "Social Networking": "M8 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zm8 0a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM3 19c0-3 2.5-5 5-5s5 2 5 5M11 19c.4-2.2 2.2-4 5-4s4.6 1.8 5 4",
    "Lifestyle": "M12 20s-7-4.4-7-9.2C5 8 6.8 6.4 9 6.4c1.3 0 2.4.6 3 1.6.6-1 1.7-1.6 3-1.6 2.2 0 4 1.6 4 4.4C19 15.6 12 20 12 20z",
    "Utilities": "M14.5 6.5a3.5 3.5 0 0 0-4.7 4.2L4 16.5 7.5 20l5.8-5.8a3.5 3.5 0 0 0 4.2-4.7l-2.2 2.2-1.8-1.8z",
    "Shopping": "M6 8h12l-1 12H7L6 8zm3 0V7a3 3 0 0 1 6 0v1",
    "Navigation": "M12 21s6-5.2 6-10a6 6 0 1 0-12 0c0 4.8 6 10 6 10zm0-8a2 2 0 1 0 0-4 2 2 0 0 0 0 4z",
    "Travel": "M3 13l18-7-4 8 2 5-4-2-3 4-1-5-5-1 4-3-7-1z",
    "Sports": "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zm0 0c2-3 2-15 0-18m0 18c-2-3-2-15 0-18M4 9h16M4 15h16",
    "Food & Drink": "M7 3v8M5 3v5a2 2 0 0 0 4 0V3M7 11v10M16 3c2 2 2 5 0 7v11",
    "Health & Fitness": "M12 20s-7-4.4-7-9.2C5 8 6.8 6.4 9 6.4c1.3 0 2.4.6 3 1.6.6-1 1.7-1.6 3-1.6 2.2 0 4 1.6 4 4.4C19 15.6 12 20 12 20zM8 12h2l1-2 2 4 1-2h2",
    "News": "M5 5h11v14H5zM16 8h3v11h-3M8 9h5M8 12h5M8 15h3",
    "Reference": "M4 6c3-1 5-1 8 1 3-2 5-2 8-1v12c-3-1-5-1-8 1-3-2-5-2-8-1zM12 7v12",
    "Catalogs": "M4 4h7v7H4zm9 0h7v7h-7zM4 13h7v7H4zm9 0h7v7h-7z",
    "Books": "M5 5h4v14H5zm5 0h4v14h-4zm5 1h4v13h-4z",
    "Medical": "M12 4v16M4 12h16",
    "Developer Tools": "M8 8l-4 4 4 4M16 8l4 4-4 4M13 6l-2 12",
    "Graphics & Design": "M4 17l6-6 3 3 7-8M4 20h16",
    "Weather": "M7 16a4 4 0 1 1 1-7.8A5 5 0 0 1 18 10a3.5 3.5 0 0 1 0 7H7z",
    "Magazines & Newspapers": "M7 5h11v15H7zM4 7v13h11M10 9h5M10 12h5"
  };
  var HOME_ICON = "<svg viewBox=\"0 0 24 24\" width=\"20\" height=\"20\" aria-hidden=\"true\"><path fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linecap=\"round\" stroke-linejoin=\"round\" d=\"M4 11.5L12 4l8 7.5V20H4zM9.5 20v-6h5v6\"/></svg>";
  var LOGIN_ICON = "<svg viewBox=\"0 0 24 24\" width=\"24\" height=\"24\" aria-hidden=\"true\"><circle cx=\"12\" cy=\"12\" r=\"9\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\"/><circle cx=\"12\" cy=\"10\" r=\"3\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\"/><path fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" d=\"M6.8 18.2c1.4-2.2 3.1-3.2 5.2-3.2s3.8 1 5.2 3.2\"/></svg>";
  var PAGE_SIZE = 24;
  var apps = [];

  function categorySymbol(name) {
    var path = CATEGORY_SYMBOLS[name] || "M5 5h14v14H5z";
    return "<svg viewBox=\"0 0 24 24\" width=\"16\" height=\"16\" aria-hidden=\"true\"><path fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" stroke-linejoin=\"round\" d=\"" + path + "\"/></svg>";
  }

  function $(id) { return document.getElementById(id); }
  function esc(value) {
    return String(value || "").replace(/[&<>"']/g, function (ch) {
      return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[ch];
    });
  }
  function uiIcon(name) {
    return "<img class=\"ui-icon\" src=\"/icons/" + esc(name) + ".png?v=2\" alt=\"\" aria-hidden=\"true\">";
  }
  function downloadLink(href, label) {
    return "<a class=\"download\" href=\"" + esc(href) + "\">" + uiIcon("download") + "<span>" + esc(label) + "</span></a>";
  }
  function decryptIcon() {
    return "<svg viewBox=\"0 0 24 24\" width=\"18\" height=\"18\" aria-hidden=\"true\"><path fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\" d=\"M12 4l8 4-8 4-8-4 8-4zm-8 8l8 4 8-4M4 16l8 4 8-4\"/></svg>";
  }
  function shareIcon() {
    return "<svg viewBox=\"0 0 24 24\" width=\"18\" height=\"18\" aria-hidden=\"true\"><circle cx=\"6\" cy=\"12\" r=\"2.2\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\"/><circle cx=\"17\" cy=\"6.5\" r=\"2.2\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\"/><circle cx=\"17\" cy=\"17.5\" r=\"2.2\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\"/><path fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" d=\"M8 11l7-3.5M8 13l7 3.5\"/></svg>";
  }
  function actionRow(downloadHref, decryptLabel, statusLabel) {
    var decrypt = decryptLabel ? "<button class=\"action-decrypt\" id=\"versionDecrypt\" type=\"button\">" + decryptIcon() + "<span>" + esc(decryptLabel) + "</span></button>" : "";
    var status = !downloadHref && !decryptLabel && statusLabel ? "<div class=\"action-status\">" + esc(statusLabel) + "</div>" : "";
    return "<div class=\"action-stack\">" +
      "<div class=\"action-row\">" +
        (downloadHref ? downloadLink(downloadHref, "Download for free") : decrypt + status) +
        "<button class=\"action-share\" id=\"versionShare\" type=\"button\" aria-label=\"Share\">" + shareIcon() + "</button>" +
      "</div>" +
      (downloadHref ? decrypt : "") +
    "</div>";
  }
  function bindActionRow(row) {
    var decrypt = $("versionDecrypt");
    if (decrypt && row) decrypt.addEventListener("click", function () { startAppVersion(row); });
    var share = $("versionShare");
    if (share) share.addEventListener("click", shareApp);
  }
  function shareApp() {
    var app = appVersionState.app || {};
    var payload = { title: app.title || "FairDump", url: location.href };
    if (navigator.share) {
      navigator.share(payload).catch(function () {});
      return;
    }
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(payload.url).then(function () {
        var button = $("versionShare");
        if (button) button.setAttribute("aria-label", "Link copied");
      }).catch(function () {});
    }
  }
  function storeIconOf(app) {
    var icon = String((app && app.icon) || "");
    if (icon.indexOf("https://") === 0 || icon.indexOf("/api/app/version-icon?") === 0) return icon;
    return "";
  }
  function iconOf(app) {
    return storeIconOf(app) || "/fairdump-icon.png";
  }
  function safeFile(url) {
    var value = String(url || "");
    if (value.indexOf("/files/") === 0 || value.indexOf("/v1/web/decrypt/") === 0) return value;
    return "";
  }
  function appHref(app) {
    return "/app?id=" + encodeURIComponent(app.id || "");
  }
  function ago(unix) {
    var t = Number(unix) || 0;
    if (!t) return "";
    var sec = Math.max(0, Math.round(Date.now() / 1000 - t));
    if (sec < 60) return "just now";
    if (sec < 3600) {
      var mins = Math.floor(sec / 60);
      return mins + (mins === 1 ? " minute ago" : " minutes ago");
    }
    if (sec < 86400) {
      var hours = Math.floor(sec / 3600);
      return hours + (hours === 1 ? " hour ago" : " hours ago");
    }
    var days = Math.floor(sec / 86400);
    return days + (days === 1 ? " day ago" : " days ago");
  }
  function agoShort(unix) {
    var t = Number(unix) || 0;
    if (!t) return "";
    var sec = Math.max(0, Math.round(Date.now() / 1000 - t));
    if (sec < 60) return "just now";
    if (sec < 3600) return Math.floor(sec / 60) + " min ago";
    if (sec < 86400) return Math.floor(sec / 3600) + " hr ago";
    var days = Math.floor(sec / 86400);
    return days + (days === 1 ? " day ago" : " days ago");
  }
  function shortName(title) {
    var name = String(title || "App").trim();
    var cut = name.split(/\s+[-–—|]\s+|:\s+/)[0].trim();
    return cut || name;
  }
  function mb(size) {
    var n = Number(size) || 0;
    if (!n) return "—";
    return String(Math.max(1, Math.round(n / (1024 * 1024))));
  }
  function params() { return new URLSearchParams(location.search); }
  function genreKey(value) {
    return String(value || "").toLowerCase().replace(/&/g, "and").replace(/[^a-z0-9]+/g, " ").trim();
  }
  function genreGroup(genre) {
    var key = genreKey(genre);
    if (!key) return "Other";
    for (var i = 0; i < GENRE_GROUPS.length; i++) {
      var group = GENRE_GROUPS[i];
      for (var j = 0; j < group.genres.length; j++) {
        if (genreKey(group.genres[j]) === key) return group.name;
      }
    }
    if (GENRE_GROUPS.some(function (group) { return genreKey(group.name) === key; })) return genre;
    return "Other";
  }
  function appsQuery(next) {
    next = next || {};
    var query = [];
    var os = Object.prototype.hasOwnProperty.call(next, "os") ? next.os : (params().get("os") || "");
    var genre = Object.prototype.hasOwnProperty.call(next, "genre") ? next.genre : (params().get("genre") || "");
    var q = Object.prototype.hasOwnProperty.call(next, "q") ? next.q : (params().get("q") || "");
    var page = next.page;
    if (os) query.push("os=" + encodeURIComponent(os));
    if (genre) query.push("genre=" + encodeURIComponent(genre));
    if (q) query.push("q=" + encodeURIComponent(q));
    if (page && page > 1) query.push("page=" + encodeURIComponent(page));
    return "/apps" + (query.length ? "?" + query.join("&") : "");
  }
  function matchesQuery(app, q) {
    if (!q) return true;
    var blob = [app.title, app.name, app.version, app.bundleId, app.seller, app.genre, app.trackId, platformLabel(appPlatform(app)) || "iOS"].join(" ").toLowerCase();
    return blob.indexOf(q) >= 0;
  }
  function filtered() {
    var q = (params().get("q") || "").trim().toLowerCase();
    var genre = params().get("genre") || "";
    var want = genreKey(genre);
    var os = uiPlatform(params().get("os") || "");
    var wantOs = params().get("os") ? os : "";
    return apps.filter(function (app) {
      if (wantOs === "testflight") {
        if (!app.testflight && String(app.version || "") !== "TestFlight beta" && appPlatform(app) !== "testflight") return false;
      } else if (wantOs && appPlatform(app) !== wantOs) return false;
      if (want && genreKey(genreGroup(app.genre)) !== want && genreKey(app.genre) !== want) return false;
      return matchesQuery(app, q);
    });
  }

  function footerHtml(list) {
    var trending = (list || apps).slice(0, 4).map(function (app) {
      return "<li><a href=\"" + esc(appHref(app)) + "\">" + esc(app.title || "App") + " ipa</a></li>";
    }).join("");
    return (
      "<footer class=\"foot\">" +
        "<div class=\"brand\">" +
          "<img src=\"/fairdump-logo.png\" alt=\"\">" +
          "<h3>FairDump</h3>" +
          "<p>Decrypted IPAs from the web and the FairDump channel.</p>" +
        "</div>" +
        "<div><h4>TRENDING IPAS</h4><ul>" + (trending || "<li>YouTube ipa</li>") + "</ul></div>" +
        "<div><h4>CONNECT</h4><ul>" +
          "<li><a href=\"/request\">Request decrypt</a></li>" +
          "<li><a href=\"/dylibs\">Dylib library</a></li>" +
          "<li><a href=\"https://t.me/FairDumpBot\" rel=\"noopener\">Telegram bot</a></li>" +
          "<li><a class=\"login\" href=\"/login\">Login</a></li>" +
        "</ul>" +
        "<a class=\"foot-promo\" href=\"/imsg\">" +
          "<strong>imsg</strong>" +
          "<span>iMessage from Telegram</span>" +
        "</a></div>" +
        "<p class=\"copy\">© " + new Date().getFullYear() + " FairDump. All rights reserved.</p>" +
      "</footer>"
    );
  }

  function paintFooter(list) {
    var slot = $("footer");
    if (slot) slot.outerHTML = footerHtml(list);
    if (signedInUser) paintLoginLinks(signedInUser);
  }

  function bindIconFallback(root) {
    (root || document).querySelectorAll("img[data-fallback]").forEach(function (img) {
      if (img.getAttribute("data-fallback-bound")) return;
      img.setAttribute("data-fallback-bound", "1");
      img.addEventListener("error", function () {
        var store = img.getAttribute("data-store-icon") || "";
        var current = img.getAttribute("src") || "";
        if (store && current !== store) {
          img.src = store;
          return;
        }
        if (current.indexOf("/fairdump-icon.png") === -1) img.src = "/fairdump-icon.png";
      });
    });
  }
  function iconTag(app) {
    var store = storeIconOf(app);
    return "<img data-fallback" + (store ? " data-store-icon=\"" + esc(store) + "\"" : "") + " src=\"" + esc(iconOf(app)) + "\" alt=\"\">";
  }
  function showDetailIcon(app, row) {
    var icon = $("detailIcon");
    if (!icon) return;
    var store = storeIconOf(app) || iconOf(app);
    icon.setAttribute("data-store-icon", store);
    var next = store;
    if (row && row.icon) {
      var candidate = String(row.icon);
      if (candidate.indexOf("https://") === 0 || candidate.indexOf("/api/") === 0) next = candidate;
    }
    if ((icon.getAttribute("src") || "") === next) return;
    icon.setAttribute("data-icon-want", next);
    if (next.indexOf("/api/") !== 0) {
      icon.src = next;
      return;
    }
    var probe = new Image();
    probe.onload = function () {
      if ($("detailIcon") === icon && icon.getAttribute("data-icon-want") === next) icon.src = next;
    };
    probe.onerror = function () {
      if ($("detailIcon") === icon && icon.getAttribute("data-icon-want") === next && store) icon.src = store;
    };
    probe.src = next;
  }

  function renderHome() {
    var grid = $("recent");
    if (!grid) return;
    grid.removeAttribute("aria-busy");
    grid.innerHTML = apps.slice(0, 6).map(function (app) {
      return (
        "<a href=\"" + esc(appHref(app)) + "\">" +
          iconTag(app) +
          "<strong>" + esc(shortName(app.title)) + "</strong>" +
          "<span>" + esc(app.version || "") + "</span>" +
        "</a>"
      );
    }).join("");
    bindIconFallback(grid);
    paintFooter(apps);
  }

  function renderApps() {
    var list = filtered();
    var page = Math.max(1, parseInt(params().get("page") || "1", 10) || 1);
    var pages = Math.max(1, Math.ceil(list.length / PAGE_SIZE));
    if (page > pages) page = pages;
    var slice = list.slice((page - 1) * PAGE_SIZE, page * PAGE_SIZE);
    var genre = params().get("genre") || "";
    var q = params().get("q") || "";
    var os = params().get("os") || "";
    var osLabel = os ? (platformLabel(os) || "iOS") : "";
    var crumbs = $("crumbs");
    if (crumbs) {
      crumbs.innerHTML =
        "<a href=\"/\" aria-label=\"Home\">" + HOME_ICON + "</a><span>›</span>" +
        "<a href=\"/apps\">Applications</a>" +
        (osLabel ? "<span>›</span>" + (genre || q ? "<a href=\"" + esc(appsQuery({ os: os, genre: "", q: "", page: 1 })) + "\">" + esc(osLabel) + "</a>" : "<span class=\"here\">" + esc(osLabel) + "</span>") : "") +
        (genre ? "<span>›</span><span class=\"here\">" + esc(genre) + "</span>" : "") +
        (q ? "<span>›</span><span class=\"here\">" + esc(q) + "</span>" : "");
    }
    var osPick = $("osPick");
    if (osPick) {
      var present = {};
      apps.forEach(function (app) { present[appPlatform(app)] = true; });
      var osLinks = [{ id: "", label: "All" }].concat(OS_OPTIONS.filter(function (opt) { return present[opt.id]; }));
      osPick.hidden = osLinks.length <= 2 && !os;
      osPick.innerHTML = osLinks.map(function (opt) {
        var href = appsQuery({ os: opt.id, genre: genre, q: q, page: 1 });
        var on = (opt.id || "") === os ? " class=\"on\"" : "";
        return "<a href=\"" + esc(href) + "\"" + on + ">" + esc(opt.label) + "</a>";
      }).join("");
    }
    var chips = $("chips");
    if (chips) {
      chips.hidden = !!genre || !!q;
      var pool = apps.filter(function (app) { return !os || appPlatform(app) === uiPlatform(os); });
      var groups = {};
      pool.forEach(function (app) {
        var name = genreGroup(app.genre);
        groups[name] = (groups[name] || 0) + 1;
      });
      var names = GENRE_GROUPS.map(function (group) { return group.name; }).concat(["Other"]);
      chips.innerHTML = names.filter(function (name) { return groups[name]; }).map(function (name) {
        var href = appsQuery({ os: os, genre: name, q: "", page: 1 });
        return "<a href=\"" + esc(href) + "\">" + categorySymbol(name) + "<span>" + esc(name) + "</span></a>";
      }).join("");
    }
    var grid = $("grid");
    var empty = $("empty");
    if (grid) {
      grid.innerHTML = slice.map(function (app) {
        var meta = [app.version, platformLabel(appPlatform(app)) || "iOS", agoShort(app.date)].filter(Boolean).join(" • ");
        return (
          "<a class=\"card\" href=\"" + esc(appHref(app)) + "\">" +
            iconTag(app) +
            "<span><strong>" + esc(app.title || "App") + "</strong><span class=\"meta-line\">" + esc(meta) + "</span></span>" +
          "</a>"
        );
      }).join("");
      bindIconFallback(grid);
    }
    if (empty) empty.hidden = slice.length > 0;
    var pager = $("pager");
    if (pager) {
      var next = page < pages
        ? "<a href=\"" + pageHref(page + 1) + "\" aria-label=\"Next page\">›</a>"
        : "";
      var prev = page > 1
        ? "<a href=\"" + pageHref(page - 1) + "\" aria-label=\"Previous page\">‹</a>"
        : "";
      pager.innerHTML = prev + "<span>Page " + page + "</span>" + next;
      pager.hidden = list.length === 0;
    }
    paintFooter(list.length ? list : apps);
  }

  function pageHref(page) {
    return appsQuery({ page: page });
  }

  function renderApp() {
    var id = params().get("id") || "";
    var app = apps.filter(function (row) { return String(row.id) === id; })[0];
    var root = $("detail");
    if (!root) return;
    if (!app && id && renderApp.lookup !== id) {
      renderApp.lookup = id;
      fetch("/api/app/versions?id=" + encodeURIComponent(id) + "&platform=iphone", { credentials: "same-origin" })
        .then(function (res) { return res.json().then(function (body) { return { ok: res.ok, body: body }; }); })
        .then(function (result) {
          renderApp.lookup = "";
          var canonicalId = result.ok && result.body ? String(result.body.appId || "") : "";
          var canonical = canonicalId ? apps.filter(function (row) { return String(row.id) === canonicalId; })[0] : null;
          if (!canonical || String(canonical.id) === id) {
            root.innerHTML = "<p class=\"empty\">That IPA is not in the library.</p>";
            paintFooter(apps);
            return;
          }
          var next = new URL(location.href);
          next.searchParams.set("id", canonical.id);
          history.replaceState(null, "", next.pathname + next.search);
          renderApp();
        })
        .catch(function () {
          renderApp.lookup = "";
          root.innerHTML = "<p class=\"empty\">That IPA is not in the library.</p>";
          paintFooter(apps);
        });
      return;
    }
    if (!app) {
      root.innerHTML = "<p class=\"empty\">That IPA is not in the library.</p>";
      paintFooter(apps);
      return;
    }
    document.title = (app.title || "App") + " — FairDump";
    var genre = app.genre || "";
    var crumbs = $("crumbs");
    if (crumbs) {
      crumbs.innerHTML =
        "<a href=\"/\" aria-label=\"Home\">" + HOME_ICON + "</a><span>›</span>" +
        "<a href=\"/apps\">Applications</a>" +
        (genre ? "<span>›</span><a href=\"" + esc(appsQuery({ genre: genreGroup(genre), os: "", q: "", page: 1 })) + "\">" + esc(genreGroup(genre)) + "</a>" : "") +
        "<span>›</span><span class=\"here\">" + esc(app.title || "App") + "</span>";
    }
    var startPlatform = appPlatform(app);
    appVersionState.platform = startPlatform;
    var shots = startPlatform === "iphone" && Array.isArray(app.screenshots) ? app.screenshots.filter(function (url) {
      return String(url).indexOf("https://") === 0;
    }) : [];
    var wash = (Array.isArray(app.screenshots) && app.screenshots[0]) || iconOf(app);
    var file = safeFile(app.file);
    var store = String(app.storeUrl || app.testflightInvite || "");
    if (store.indexOf("https://") !== 0) store = "";
    var storeName = store.indexOf("testflight.apple.com/join/") !== -1 ? "TestFlight" : "Apple";
    var compat = app.minOs ? ("iOS or iPadOS " + app.minOs + "+") : "iOS";
    root.innerHTML =
      "<section class=\"banner\">" +
        "<img class=\"wash\" alt=\"\" src=\"" + esc(wash) + "\">" +
        "<div class=\"shade\"></div>" +
        "<div class=\"banner-row\">" +
          "<div class=\"banner-side\">" +
            "<div class=\"banner-side-row\">" +
              "<a class=\"verify-link\" href=\"/diagnostics?id=" + encodeURIComponent(app.id || "") + "\">" +
                "<img src=\"/verify-icon.png\" alt=\"\">" +
                "<span class=\"verify-caption\">Verified<svg class=\"verify-check\" viewBox=\"0 0 12 12\" aria-hidden=\"true\"><path fill=\"none\" stroke=\"#3d8bfd\" stroke-width=\"1.8\" stroke-linecap=\"round\" stroke-linejoin=\"round\" d=\"M2.2 6.2l2.3 2.3 5.3-5.2\"/></svg></span>" +
              "</a>" +
            "</div>" +
            "<p class=\"device-line device-icons\" id=\"deviceLine\"></p>" +
            "<p class=\"device-os\" id=\"deviceCompat\">" + esc(compat) + "</p>" +
            "<div class=\"patch-actions\">" +
              "<button class=\"patch-icon\" id=\"tweakAsk\" type=\"button\" aria-haspopup=\"dialog\">" + uiIcon("sparkle") + "<span>Tweak it</span></button>" +
              "<button class=\"patch-icon\" id=\"patchAsk\" type=\"button\">" + uiIcon("patch-mark") + "<span>Need a Patch?</span></button>" +
            "</div>" +
          "</div>" +
          "<div class=\"who\">" +
            "<img id=\"detailIcon\" data-fallback" + (storeIconOf(app) ? " data-store-icon=\"" + esc(storeIconOf(app)) + "\"" : "") + " src=\"" + esc(iconOf(app)) + "\" alt=\"\">" +
            "<div><h1>" + esc(app.title || "App") + "</h1>" + (app.bundleId ? "<p class=\"bundle-id\">" + esc(app.bundleId) + "</p>" : "") + "<p>" + esc(app.seller || "FairDump") + "</p></div>" +
          "</div>" +
          "<p class=\"changelog\" id=\"changelog\">" + esc(app.releaseNotes || "No changelog for this version.") + "</p>" +
        "</div>" +
      "</section>" +
      "<div class=\"app-versions\">" +
        "<div id=\"versionAction\"><div class=\"download-slot\" aria-hidden=\"true\"></div></div>" +
        "<div class=\"decrypt-run\" id=\"versionRun\" hidden>" +
          "<div class=\"decrypt-bars\" id=\"versionBars\">" +
            "<label>Download <span class=\"bar\"><i id=\"versionBarDownload\"></i></span></label>" +
            "<label>Decrypt <span class=\"bar\"><i id=\"versionBarDecrypt\"></i></span></label>" +
            "<label>Save <span class=\"bar\"><i id=\"versionBarSave\"></i></span></label>" +
          "</div>" +
          "<pre class=\"decrypt-log\" id=\"versionLog\"></pre>" +
        "</div>" +
      "</div>" +
      "<div id=\"shotBlock\" data-shots=\"" + esc(shots.join("\n")) + "\">" + shotMarkup(shots) + "</div>" +
      "<div class=\"facts\">" +
        "<div class=\"fact\"><b>REGIONS</b><strong>US</strong><span>App Store</span></div>" +
        "<div class=\"fact\"><b>SIZE</b><strong id=\"detailSize\">" + esc(mb(app.size || app.storeSize)) + "</strong><span>MB</span></div>" +
        "<div class=\"fact\"><b>STORE</b><strong>" + storeName + "</strong>" +
          (store ? "<a class=\"fact-link\" href=\"" + esc(store) + "\" rel=\"noopener\">" + uiIcon("open") + "<span>Link</span></a>" : "<span>Link</span>") +
        "</div>" +
      "</div>" +
      "<div class=\"meta-row\">" +
        "<div class=\"meta\">" +
          "<p class=\"version-meta\"><small><span id=\"versionQuota\"></span>Versions</small><span class=\"version-select-wrap\"><button class=\"version-select-btn\" id=\"versionSelectBtn\" type=\"button\" aria-haspopup=\"listbox\" aria-expanded=\"false\">" + uiIcon("list") + "<strong id=\"detailVersion\">" + esc(app.version || "—") + "</strong><span class=\"version-chevron\" aria-hidden=\"true\"></span></button><span class=\"version-menu\" id=\"versionMenu\" role=\"listbox\" hidden></span></span></p>" +
          "<p><small>Updated at</small><strong>" + esc(ago(app.date) || "—") + "</strong></p>" +
          "<p><small>Decrypted</small><span class=\"by\"><img src=\"/fairdump-logo.png\" alt=\"\"><strong>FairDumpBot</strong></span></p>" +
        "</div>" +
        "<div class=\"patch-card\" id=\"patchCard\" hidden></div>" +
      "</div>" +
""
    bindIconFallback(root);
    bindPatchAsk(app);
    bindTweakAsk(app);
    var banner = root.querySelector(".banner");
    if (banner && wash) banner.style.backgroundImage = "url(\"" + wash.replace(/"/g, "") + "\")";
    paintFooter(apps);
    loadAppVersions(app);
  }

  var appVersionState = { app: null, versions: [], page: 1, selected: "", quota: null, poll: 0, platform: "iphone" };

  function appPlatform(app) {
    var plat = uiPlatform(app && app.platform);
    if (plat !== "iphone") return plat;
    var text = String((app && app.title) || "") + " " + String((app && app.name) || "");
    if (/visionOS/i.test(text)) return "visionos";
    if (/tvOS/i.test(text)) return "appletv";
    if (/iPadOS/i.test(text)) return "ipad";
    if (/watchOS/i.test(text)) return "watchos";
    return "iphone";
  }

  function downloadPlatform(value) {
    var raw = String(value || "iphone").toLowerCase();
    if (raw === "appletv" || raw === "tvos" || raw === "tv") return "appletv";
    if (raw === "visionos" || raw === "vision") return "visionos";
    if (raw === "ipad" || raw === "ipados") return "ipad";
    if (raw === "watchos" || raw === "watch") return "watchos";
    return "iphone";
  }

  function uiPlatform(value) {
    var raw = String(value || "iphone").toLowerCase();
    if (raw === "testflight" || raw === "tf") return "testflight";
    return downloadPlatform(raw);
  }

  function deviceIcon(name) {
    var image = name === "iPhone" ? "iphone"
      : name === "iPad" ? "ipad"
      : name === "Apple TV" ? "appletv"
      : name === "Apple Vision" ? "vision-ok"
      : name === "Apple Watch" ? "watch"
      : name === "TestFlight" ? "testflight"
      : "";
    if (!image) return "";
    return "<span class=\"device-icon\" title=\"" + esc(name) + "\" aria-label=\"" + esc(name) + "\">" + uiIcon(image) + "</span>";
  }

  function deviceIcons(names) {
    return (names || []).map(deviceIcon).join("");
  }

  function shotMarkup(shots) {
    if (!shots.length) return "<div class=\"shots shots-empty\"><p>No screenshots for this platform.</p></div>";
    return "<div class=\"shots\">" + shots.map(function (url) {
      return "<img alt=\"\" src=\"" + esc(url) + "\">";
    }).join("") + "</div><div class=\"dots\">" + shots.map(function (_, i) {
      return "<i" + (i === 0 ? " class=\"on\"" : "") + "></i>";
    }).join("") + "</div>";
  }

  function paintAppPresentation(app, presentation) {
    var view = presentation || {};
    var platform = uiPlatform(view.platform || appVersionState.platform);
    var devices = Array.isArray(view.devices) && view.devices.length ? view.devices : (
      platform === "appletv" ? ["Apple TV"]
        :       platform === "visionos" ? ["Apple Vision"]
        : platform === "ipad" ? ["iPad"]
        : platform === "watchos" ? ["Apple Watch"]
        : platform === "testflight" ? ["TestFlight"].concat(app.devices || [])
        : ((app.devices && app.devices.length) ? app.devices : ["iPhone", "iPad"])
    );
    if (app && app.testflight && devices.indexOf("TestFlight") < 0) {
      devices = ["TestFlight"].concat(devices);
    }
    var deviceHtml = deviceIcons(devices);
    if ($("deviceLine") && $("deviceLine").getAttribute("data-painted") !== deviceHtml) {
      $("deviceLine").innerHTML = deviceHtml;
      $("deviceLine").setAttribute("data-painted", deviceHtml);
    }
    if ($("deviceCompat")) {
      var compat = view.compat || (platform === "appletv" ? "tvOS" : platform === "visionos" ? "visionOS" : platform === "ipad" ? "iPadOS" : platform === "watchos" ? "watchOS" : platform === "testflight" ? "TestFlight" : (app.minOs ? ("iOS or iPadOS " + app.minOs + "+") : "iOS"));
      if ($("deviceCompat").textContent !== compat) $("deviceCompat").textContent = compat;
    }
    var shots = Array.isArray(view.screenshots) ? view.screenshots.filter(function (url) {
      return String(url).indexOf("https://") === 0;
    }) : [];
    if ($("shotBlock") && (presentation || platform !== "iphone")) {
      var shotKey = shots.join("\n");
      if ($("shotBlock").getAttribute("data-shots") !== shotKey) {
        $("shotBlock").setAttribute("data-shots", shotKey);
        $("shotBlock").innerHTML = shotMarkup(shots);
      }
    }
  }

  function platformLabel(value) {
    var plat = uiPlatform(value);
    if (plat === "appletv") return "tvOS";
    if (plat === "visionos") return "visionOS";
    if (plat === "ipad") return "iPadOS";
    if (plat === "watchos") return "watchOS";
    if (plat === "testflight") return "TestFlight";
    if (plat === "iphone") return "iOS";
    return "";
  }

  function paintPlatformPick(root, platform, onPick) {
    if (!root) return;
    var platformIcons = { iphone: "iphone", ipad: "ipad", appletv: "remote", visionos: "vision", watchos: "watch", testflight: "testflight" };
    root.querySelectorAll("button").forEach(function (button) {
      var key = button.getAttribute("data-platform") || "iphone";
      if (!button.getAttribute("data-icon") && platformIcons[key]) {
        button.setAttribute("data-icon", "1");
        button.insertAdjacentHTML("afterbegin", uiIcon(platformIcons[key]));
      }
      var on = key === platform;
      button.classList.toggle("on", on);
      if (!button.getAttribute("data-bound")) {
        button.setAttribute("data-bound", "1");
        button.addEventListener("click", function () {
          onPick(button.getAttribute("data-platform") || "iphone");
        });
      }
    });
  }

  function versionNote(row) {
    if (row.decrypted) return "Decrypted";
    var requests = (appVersionState.quota && appVersionState.quota.requests) || [];
    var mine = requests.filter(function (item) {
      return String(item.versionId || "") === String(row.versionId || "")
        && downloadPlatform(item.platform) === downloadPlatform(appVersionState.platform);
    })[0];
    if (mine && mine.status === "waiting") return "Waiting for approval";
    if (mine && mine.jobId && mine.status !== "denied" && mine.status !== "failed" && mine.status !== "cancelled") return "Decrypting";
    if (row.isCurrent) return "Current version";
    return row.releaseDate ? String(row.releaseDate).slice(0, 10) : "";
  }

  function setVersionMenu(open) {
    var menu = $("versionMenu");
    var button = $("versionSelectBtn");
    if (!menu || !button) return;
    menu.hidden = !open;
    button.setAttribute("aria-expanded", open ? "true" : "false");
    if (open) menu.scrollTop = 0;
  }

  function paintPageIcons(page) {
    var marks = {
      requests: ["bell", "My Requests"],
      library: ["library", "My Library"],
      upgrade: ["sparkle", "Upgrade"],
      password: ["pen", ""],
      settings: ["flash-off", ""],
      redeem: ["download", ""]
    };
    var mark = marks[page];
    if (mark) {
      var heading = document.querySelector("h1");
      if (heading && !heading.querySelector(".ui-icon")) heading.insertAdjacentHTML("afterbegin", uiIcon(mark[0]));
      var construction = document.querySelector(".construction-icon");
      if (construction) construction.innerHTML = uiIcon(mark[0]);
    }
    var request = $("requestBtn");
    if (request && !request.querySelector(".ui-icon")) request.insertAdjacentHTML("afterbegin", uiIcon("transfer"));
  }

  function selectedVersion() {
    return appVersionState.versions.filter(function (row) {
      return String(row.versionId || row.versionString) === appVersionState.selected;
    })[0] || null;
  }

  function bindPatchAsk(app) {
    var button = $("patchAsk");
    if (!button) return;
    button.addEventListener("click", function () { requestPatch(app); });
  }

  function bindTweakAsk(app) {
    var button = $("tweakAsk");
    if (!button) return;
    button.addEventListener("click", function () { requestTweak(app); });
  }

  function versionIsDecrypted(row, app) {
    if (!row) return false;
    var quota = appVersionState.quota || {};
    var requests = quota.requests || [];
    var mine = requests.filter(function (item) {
      return String(item.versionId || "") === String(row.versionId || "")
        && downloadPlatform(item.platform) === downloadPlatform(appVersionState.platform);
    })[0];
    if (mine && mine.ready && safeFile(mine.file)) return true;
    if (row.decrypted && safeFile(row.file)) return true;
    if (!row.versionId && safeFile(app.file) && String(row.versionString || "") === String(app.version || "")) return true;
    return false;
  }

  function patchNotice(card, title, detail, icon) {
    var mark = icon ? "<img class=\"patch-lock\" src=\"" + esc(icon) + "\" alt=\"\">" : "";
    card.innerHTML = mark + "<div><strong>" + esc(title) + "</strong><p>" + esc(detail) + "</p></div>";
  }

  var decryptFirstDetail = "A patch can only be added to a decrypted IPA. This version is still encrypted, so there is no file to repackage yet. Tap Decrypt IPA, wait until the download is ready, then tap Need a Patch again.";
  var tweakDecryptFirstDetail = "A tweak can only be added to a decrypted IPA. This version is still encrypted, so there is no file to repackage yet. Tap Decrypt IPA, wait until the download is ready, then tap Tweak it again.";

  function showDecryptFirst(card, detail) {
    patchNotice(card, "Decrypt this version first", detail || decryptFirstDetail, "/icons/encrypted.png?v=2");
  }

  function requestPatch(app) {
    var card = $("patchCard");
    var row = selectedVersion();
    if (!card) return;
    card.hidden = false;
    card.classList.add("tweak-result");
    if (!row && appVersionState.versions.length) {
      patchNotice(card, "Pick a version first", "Choose the version you want to patch from the version list.");
      return;
    }
    if (row && !versionIsDecrypted(row, app)) {
      showDecryptFirst(card);
      return;
    }
    var versionLabel = $("detailVersion");
    var versionText = (row && row.versionString) || (versionLabel && versionLabel.textContent) || app.version || "";
    var icon = (row && row.icon) || iconOf(app);
    card.innerHTML =
      "<img src=\"" + esc(icon) + "\" alt=\"\">" +
      "<div><strong>" + esc(app.title || "App") + "</strong>" +
      "<p>Version " + esc(versionText) + "</p>" +
      (app.bundleId ? "<p>" + esc(app.bundleId) + "</p>" : "") +
      "<p id=\"patchFixed\">Fixed: iCloud, app groups, Siri, VPN, and IAP Patching</p>" +
      "<p class=\"patch-thanks\"><img class=\"mrzefv-mark\" src=\"/icons/mrzefv.png?v=1\" alt=\"\"> by MrZEfv</p>" +
      "<a class=\"patch-download\" href=\"#\" id=\"patchDownload\">Download patched IPA</a>" +
      "</div>";
    var download = $("patchDownload");
    var readyFile = "";
    function startPatch(version) {
      return fetch("/api/app/patch", {
        method: "POST",
        credentials: "same-origin",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          id: app.id || "",
          version: version,
          platform: appVersionState.platform || "iphone"
        })
      }).then(function (res) {
        return res.json().then(function (body) { return { ok: res.ok, body: body }; });
      }).then(function (result) {
        var data = result.body || {};
        if (!result.ok) throw new Error(data.error || "Could not patch this IPA.");
        readyFile = data.file || "";
        if (download && readyFile) download.setAttribute("href", readyFile);
        var fixed = $("patchFixed");
        if (fixed && data.fixed) fixed.textContent = "Fixed: " + data.fixed;
        return readyFile;
      });
    }
    var patching;
    if (row) {
      patching = startPatch(row.versionString || versionText);
    } else {
      patching = new Promise(function (resolve, reject) {
        var tries = 0;
        var wait = setInterval(function () {
          tries += 1;
          var ready = selectedVersion();
          if (ready) {
            clearInterval(wait);
            if (!versionIsDecrypted(ready, app)) {
              reject(new Error("decrypt-first"));
              return;
            }
            startPatch(ready.versionString || versionText).then(resolve, reject);
          } else if (tries > 40) {
            clearInterval(wait);
            reject(new Error("Could not patch this IPA."));
          }
        }, 100);
      });
    }
    if (download) {
      download.addEventListener("click", function (event) {
        if (readyFile) return;
        event.preventDefault();
        patching.then(function (file) {
          if (file) location.href = file;
        }).catch(function (err) {
          if (err && err.message === "decrypt-first") {
            showDecryptFirst(card);
            return;
          }
          patchNotice(card, "Could not patch this IPA", err.message || "The patch could not be added to this version.");
        });
      });
    }
    patching.catch(function (err) {
      if (err && err.message === "decrypt-first") {
        showDecryptFirst(card);
        return;
      }
      patchNotice(card, "Could not patch this IPA", err.message || "The patch could not be added to this version.");
    });
  }

  function showTweakCard(card) {
    card.hidden = false;
    card.classList.remove("tweak-panel");
    card.classList.remove("tweak-result");
    if (card.scrollIntoView) card.scrollIntoView({ block: "nearest", behavior: "smooth" });
  }

  function requestTweak(app) {
    var card = $("patchCard");
    var row = selectedVersion();
    if (!card) return;
    showTweakCard(card);
    if (!row && appVersionState.versions.length) {
      patchNotice(card, "Pick a version first", "Choose the version you want to tweak from the version list.");
      return;
    }
    if (row && !versionIsDecrypted(row, app)) {
      showDecryptFirst(card, tweakDecryptFirstDetail);
      return;
    }
    var versionLabel = $("detailVersion");
    var versionText = (row && row.versionString) || (versionLabel && versionLabel.textContent) || app.version || "";
    var icon = (row && row.icon) || iconOf(app);
    var marked = {};
    var openSet = "";

    function postTweak(body) {
      return fetch("/api/app/tweak", {
        method: "POST",
        credentials: "same-origin",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body)
      }).then(function (res) {
        return res.json().then(function (payload) { return { ok: res.ok, body: payload }; });
      });
    }

    function showSets(sets, version) {
      card.classList.add("tweak-panel");
      card.innerHTML = "<div class=\"tweak-sets\" id=\"tweakSets\"></div>";
      var box = $("tweakSets");
      (sets || []).forEach(function (set) {
        if (openSet && openSet !== set.id) return;
        var wrap = document.createElement("div");
        wrap.className = "tweak-set-wrap";
        var button = document.createElement("button");
        button.type = "button";
        button.className = "tweak-set";
        button.setAttribute("aria-expanded", openSet === set.id ? "true" : "false");
        var label = document.createElement("span");
        label.className = "tweak-set-name";
        label.textContent = set.name || "Set";
        button.appendChild(label);
        if (set.icon && String(set.icon).indexOf("https://") === 0) {
          var art = document.createElement("span");
          art.className = "tweak-set-art";
          var setIcon = document.createElement("img");
          setIcon.className = "tweak-set-icon";
          setIcon.alt = "";
          setIcon.src = set.icon;
          art.appendChild(setIcon);
          button.appendChild(art);
        }
        button.addEventListener("click", function () {
          openSet = openSet === set.id ? "" : set.id;
          showSets(sets, version);
        });
        wrap.appendChild(button);
        if (openSet === set.id) {
          var drop = document.createElement("div");
          drop.className = "tweak-drop";
          (set.dylibs || []).forEach(function (name) {
            var key = set.id + "\n" + name;
            var rowLabel = document.createElement("label");
            rowLabel.className = "tweak-dylib";
            var check = document.createElement("input");
            check.type = "checkbox";
            check.checked = !!marked[key];
            check.addEventListener("change", function () {
              marked[key] = check.checked;
              var go = drop.querySelector(".tweak-go");
              if (go) go.disabled = !selectedNames(set).length;
            });
            rowLabel.appendChild(check);
            String(name).split(".").forEach(function (part, index) {
              if (index) rowLabel.appendChild(document.createElement("wbr"));
              rowLabel.appendChild(document.createTextNode((index ? "." : "") + part));
            });
            drop.appendChild(rowLabel);
          });
          var go = document.createElement("button");
          go.type = "button";
          go.className = "tweak-go";
          go.textContent = "Tweak selected";
          go.disabled = !selectedNames(set).length;
          go.addEventListener("click", function () {
            showResult(version, set, selectedNames(set));
          });
          drop.appendChild(go);
          wrap.appendChild(drop);
        }
        box.appendChild(wrap);
      });
      if (card.scrollIntoView) card.scrollIntoView({ block: "center", behavior: "smooth" });
    }

    function selectedNames(set) {
      return (set.dylibs || []).filter(function (name) {
        return marked[set.id + "\n" + name];
      });
    }

    function showResult(version, set, names) {
      showTweakCard(card);
      card.classList.add("tweak-result");
      card.innerHTML =
        "<img src=\"" + esc(icon) + "\" alt=\"\">" +
        "<div><strong>" + esc(app.title || "App") + "</strong>" +
        "<p>Version " + esc(version) + "</p>" +
        (app.bundleId ? "<p>" + esc(app.bundleId) + "</p>" : "") +
        "<p>" + esc(set.name || "Set") + "</p>" +
        "<p id=\"tweakDylibs\">Adding " + esc(names.join(", ")) + "</p>" +
        "<a class=\"patch-download\" href=\"#\" id=\"tweakDownload\">Download tweaked IPA</a>" +
        "<button type=\"button\" class=\"tweak-back\" id=\"tweakBack\">Change dylibs</button>" +
        "</div>";
      var download = $("tweakDownload");
      var readyFile = "";
      var tweaking = postTweak({
        id: app.id || "",
        version: version,
        platform: appVersionState.platform || "iphone",
        set: set.id || "",
        dylibs: names
      }).then(function (result) {
        var data = result.body || {};
        if (!result.ok) throw new Error(data.error || "Could not tweak this IPA.");
        readyFile = data.file || "";
        if (download && readyFile) download.setAttribute("href", readyFile);
        var added = Array.isArray(data.dylibs) ? data.dylibs : names;
        var line = $("tweakDylibs");
        if (line) line.textContent = added.join(", ");
        return readyFile;
      });
      if (download) {
        download.addEventListener("click", function (event) {
          if (readyFile) return;
          event.preventDefault();
          tweaking.then(function (file) {
            if (file) location.href = file;
          }).catch(function (err) {
            patchNotice(card, "Could not tweak this IPA", err.message || "The acquired dylibs could not be added to this version.");
          });
        });
      }
      var back = $("tweakBack");
      if (back) {
        back.addEventListener("click", function () {
          loadSets(version);
        });
      }
      tweaking.catch(function (err) {
        patchNotice(card, "Could not tweak this IPA", err.message || "The acquired dylibs could not be added to this version.");
      });
    }

    function loadSets(version) {
      card.classList.add("tweak-panel");
      card.innerHTML = "<div><p>Loading dylib sets</p></div>";
      postTweak({
        id: app.id || "",
        version: version,
        platform: appVersionState.platform || "iphone",
        list: true
      }).then(function (result) {
        var data = result.body || {};
        if (!result.ok) throw new Error(data.error || "Could not load dylib sets.");
        showSets(data.sets || [], version);
      }).catch(function (err) {
        patchNotice(card, "Could not tweak this IPA", err.message || "The dylib sets could not be loaded.");
      });
    }

    function begin(version) {
      loadSets(version);
    }

    if (row) {
      begin(row.versionString || versionText);
      return;
    }
    var tries = 0;
    var wait = setInterval(function () {
      tries += 1;
      var ready = selectedVersion();
      if (ready) {
        clearInterval(wait);
        if (!versionIsDecrypted(ready, app)) {
          showDecryptFirst(card, tweakDecryptFirstDetail);
          return;
        }
        begin(ready.versionString || versionText);
      } else if (tries > 40) {
        clearInterval(wait);
        patchNotice(card, "Could not tweak this IPA", "Could not tweak this IPA.");
      }
    }, 100);
  }

  function paintVersionAction() {
    var box = $("versionAction");
    var row = selectedVersion();
    if (!box || !row) return;
    var versionLabel = $("detailVersion");
    if (versionLabel) versionLabel.textContent = row.versionString || "—";
    var app = appVersionState.app || {};
    if ($("detailSize")) $("detailSize").textContent = mb(row.size || app.size || app.storeSize);
    showDetailIcon(app, row);
    var quota = appVersionState.quota || {};
    var requests = quota.requests || [];
    var mine = requests.filter(function (item) {
      return String(item.versionId || "") === String(row.versionId || "")
        && downloadPlatform(item.platform) === downloadPlatform(appVersionState.platform);
    })[0];
    var file = "";
    if (mine && mine.ready && safeFile(mine.file)) file = safeFile(mine.file);
    else if (safeFile(row.file)) file = safeFile(row.file);
    else if (!row.versionId && safeFile(app.file) && String(row.versionString || "") === String(app.version || "")) file = safeFile(app.file);
    if (file) {
      box.innerHTML = actionRow(file, "Decrypt IPA");
      bindActionRow(row);
      return;
    }
    if (mine && mine.status === "waiting") {
      box.innerHTML = actionRow("", "", "Waiting for approval");
      bindActionRow(row);
      return;
    }
    if (mine && mine.jobId && mine.status !== "denied" && mine.status !== "failed") {
      box.innerHTML = actionRow("", "", "Decrypting " + row.versionString);
      bindActionRow(row);
      watchAppVersionJob(mine.jobId);
      return;
    }
    box.innerHTML = actionRow("", "Decrypt IPA");
    bindActionRow(row);
  }

  function renderAppVersionPage() {
    var menu = $("versionMenu");
    var button = $("versionSelectBtn");
    if (!menu || !button) return;
    menu.innerHTML = appVersionState.versions.map(function (item) {
      var key = String(item.versionId || item.versionString);
      var note = versionNote(item);
      var on = key === appVersionState.selected ? " on" : "";
      var amber = note === "Decrypting" ? "<i class=\"status-amber\" aria-hidden=\"true\"></i>" : "";
      return "<button type=\"button\" role=\"option\" class=\"" + on.trim() + "\" data-version=\"" + esc(key) + "\" aria-selected=\"" + (on ? "true" : "false") + "\">" + amber + "<span>" + esc(note ? item.versionString + " · " + note : item.versionString) + "</span></button>";
    }).join("");
    menu.querySelectorAll("button").forEach(function (item) {
      item.addEventListener("click", function () {
        appVersionState.selected = item.getAttribute("data-version") || "";
        renderAppVersionPage();
        paintVersionAction();
        setVersionMenu(false);
      });
    });
    if (!button.getAttribute("data-bound")) {
      button.setAttribute("data-bound", "1");
      button.addEventListener("click", function (event) {
        event.stopPropagation();
        setVersionMenu(menu.hidden);
      });
      document.addEventListener("click", function (event) {
        if (!menu.hidden && !menu.contains(event.target) && event.target !== button && !button.contains(event.target)) {
          setVersionMenu(false);
        }
      });
    }
    paintVersionAction();
  }

  function loadAppVersions(app) {
    appVersionState.app = app;
    appVersionState.page = 1;
    var platformName = platformLabel(appVersionState.platform) || "iOS";
    paintAppPresentation(app, null);
    if ($("versionQuota")) $("versionQuota").textContent = "";
    fetch("/api/app/versions?id=" + encodeURIComponent(app.id || "") + "&platform=" + encodeURIComponent(appVersionState.platform), { credentials: "same-origin" })
      .then(function (res) {
        return res.json().then(function (body) { return { ok: res.ok, body: body }; });
      })
      .then(function (result) {
        var data = result.body || {};
        if (!result.ok) throw new Error(data.error || "Could not list versions.");
        var seen = {};
        appVersionState.versions = (Array.isArray(data.versions) ? data.versions : []).filter(function (row) {
          var key = String((row && row.versionString) || "");
          if (!key || seen[key]) return false;
          seen[key] = true;
          return true;
        });
        appVersionState.quota = data;
        paintAppPresentation(app, data.presentation || null);
        var current = appVersionState.versions.filter(function (row) { return row.isCurrent && row.versionId; })[0]
          || appVersionState.versions.filter(function (row) { return row.versionId; })[0]
          || appVersionState.versions.filter(function (row) { return row.versionString === app.version; })[0]
          || appVersionState.versions[0];
        appVersionState.selected = current ? String(current.versionId || current.versionString) : "";
        if ($("versionQuota")) {
          $("versionQuota").textContent = appVersionState.versions.length ? String(appVersionState.versions.length) : "";
        }
        if (!appVersionState.versions.length) {
          if ($("detailVersion")) $("detailVersion").textContent = "—";
          if ($("detailSize")) $("detailSize").textContent = "—";
          if ($("versionAction")) $("versionAction").innerHTML = "<p class=\"hint left\">No " + platformName + " versions for this app.</p>";
          return;
        }
        renderAppVersionPage();
      })
      .catch(function () {
        appVersionState.versions = [];
        if ($("versionQuota")) $("versionQuota").textContent = "";
        if ($("detailVersion")) $("detailVersion").textContent = "—";
        if ($("versionAction")) $("versionAction").innerHTML = "<p class=\"request-error\">Could not list " + platformName + " versions.</p>";
      });
  }

  function startAppVersion(row) {
    var app = appVersionState.app || {};
    var button = $("versionDecrypt");
    if (button) button.disabled = true;
    var signedIn = !!(appVersionState.quota && appVersionState.quota.signedIn);
    fetch(signedIn ? "/api/account/app-version" : "/api/guest/app-version", {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ id: app.id, versionId: row.versionId, platform: downloadPlatform(appVersionState.platform) })
    }).then(function (res) {
      return res.json().then(function (body) { return { ok: res.ok, body: body }; });
    }).then(function (result) {
      if (!result.ok) {
        if ($("versionAction")) {
          $("versionAction").innerHTML = "<p class=\"request-error\">" + esc((result.body && result.body.error) || "Could not start that version.") + "</p>";
        }
        return;
      }
      if (result.body && result.body.status === "download" && safeFile(result.body.file)) {
        row.file = safeFile(result.body.file);
        paintVersionAction();
        return;
      }
      if (!signedIn && result.body && result.body.jobId && $("versionAction")) {
        $("versionAction").innerHTML = actionRow("", "", "Decrypting " + (row.versionString || ""));
        bindActionRow(row);
        watchAppVersionJob(result.body.jobId);
        return;
      }
      loadAppVersions(app);
    }).catch(function () {
      if ($("versionAction")) $("versionAction").innerHTML = "<p class=\"request-error\">Could not start that version.</p>";
    });
  }

  function watchAppVersionJob(jobId) {
    if (appVersionState.poll) return;
    var run = $("versionRun");
    if (run) run.hidden = false;
    function tick() {
      var jobPath = (appVersionState.quota && appVersionState.quota.signedIn) ? "/api/account/job?id=" : "/api/guest/job?id=";
      fetch(jobPath + encodeURIComponent(jobId), { credentials: "same-origin" })
        .then(function (res) { return res.json(); })
        .then(function (data) {
          var job = data.job || {};
          var bars = stageBars(job);
          setBar("versionBarDownload", bars[0]);
          setBar("versionBarDecrypt", bars[1]);
          setBar("versionBarSave", bars[2]);
          var logs = Array.isArray(job.logs) ? job.logs : [];
          if ($("versionLog")) {
            $("versionLog").textContent = logs.slice(-8).map(function (row) { return row && row.message ? row.message : ""; }).filter(Boolean).join("\n") || "Working";
          }
          if (job.status === "completed" || (job.meta && job.meta.artifactReady)) {
            clearInterval(appVersionState.poll);
            appVersionState.poll = 0;
            if (run) run.hidden = true;
            if (appVersionState.app) loadAppVersions(appVersionState.app);
          } else if (job.status === "failed" || job.status === "cancelled") {
            clearInterval(appVersionState.poll);
            appVersionState.poll = 0;
            if ($("versionLog")) $("versionLog").textContent = job.error || "Decrypt stopped";
          }
        })
        .catch(function () {});
    }
    tick();
    appVersionState.poll = setInterval(tick, 1500);
  }

  function decryptTarget(raw) {
    var value = String(raw || "").trim();
    var idMatch = value.match(/\/id(\d{5,})/i) || value.match(/^(\d{6,})$/);
    if (idMatch) return "/request?q=" + encodeURIComponent(idMatch[1]);
    if (/^https:\/\/apps\.apple\.com\//i.test(value)) return "/request?q=" + encodeURIComponent(value);
    if (/^https:\/\/testflight\.apple\.com\//i.test(value)) return "/request?q=" + encodeURIComponent(value);
    return "";
  }

  function bindSearch(form, input, mode) {
    if (!form || !input) return;
    var initial = params().get("q");
    if (initial && mode === "apps") input.value = initial;
    form.addEventListener("submit", function (event) {
      event.preventDefault();
      var q = (input.value || "").trim();
      if (!q) {
        location.href = mode === "home" ? "/apps" : "/apps";
        return;
      }
      var decrypt = decryptTarget(q);
      if (decrypt && mode === "home") {
        location.href = decrypt;
        return;
      }
      location.href = "/apps?q=" + encodeURIComponent(q);
    });
  }

  function loginLabel(user) {
    if (!user) return "Login";
    if (user.username) return "@" + user.username;
    return user.firstName || "Account";
  }

  function initials(user) {
    var source = String((user && (user.firstName || user.username)) || "U").replace(/[^A-Za-z0-9]/g, "");
    return (source.slice(0, 2) || "U").toUpperCase();
  }
  function avatarHtml(user) {
    var photo = String((user && user.photo) || "");
    if (photo.indexOf("/api/account/avatar") === 0) {
      return "<span class=\"avatar\"><img src=\"" + esc(photo) + "\" alt=\"\"></span>";
    }
    return "<span class=\"avatar\">" + esc(initials(user)) + "</span>";
  }

  function closeMenu() {
    var menu = document.getElementById("accountMenu");
    if (menu) menu.remove();
    var appsMenu = document.getElementById("appsMenu");
    if (appsMenu) appsMenu.remove();
  }
  function appById(id) {
    return apps.filter(function (app) { return String(app.id) === String(id); })[0] || null;
  }
  function requestHref(item) {
    var id = String((item && (item.appId || item.jobId)) || "");
    return id ? "/app?id=" + encodeURIComponent(id) : "/requests";
  }
  function requestIcon(item) {
    var art = String((item && item.artworkUrl) || "");
    if (art.indexOf("https://") === 0) return art;
    var app = appById(item && (item.appId || item.jobId));
    if (!app) {
      var title = String((item && (item.trackName || item.query)) || "").toLowerCase();
      app = apps.filter(function (row) { return String(row.title || "").toLowerCase() === title; })[0] || null;
    }
    return iconOf(app || {});
  }
  function isDecryptRequest(item) {
    var status = String((item && item.status) || "");
    return !!(item && item.jobId) && status !== "failed" && status !== "cancelled" && status !== "denied" && status !== "waiting";
  }
  function appsMenuRow(href, icon, title, note) {
    return "<a href=\"" + esc(href) + "\"><img data-fallback src=\"" + esc(icon) + "\" alt=\"\"><span><strong>" + esc(title) + "</strong><small>" + esc(note) + "</small></span></a>";
  }
  function appsMenuSection(title, rows, empty) {
    return "<h3>" + esc(title) + "</h3>" + (rows || "<p class=\"apps-empty\">" + esc(empty) + "</p>");
  }
  function openAppsMenu() {
    closeMenu();
    var menu = document.createElement("div");
    menu.id = "appsMenu";
    menu.className = "apps-menu";
    menu.innerHTML = "<p class=\"apps-empty\">Loading…</p>";
    menu.addEventListener("click", function (event) { event.stopPropagation(); });
    document.body.appendChild(menu);
    Promise.all([
      fetch("/api/account", { credentials: "same-origin" }).then(function (res) { return res.json().then(function (body) { return { ok: res.ok, body: body }; }); }),
      apps.length ? Promise.resolve({ apps: apps }) : fetch("/api/apps").then(function (res) { return res.json(); })
    ]).then(function (pair) {
      if (!document.getElementById("appsMenu")) return;
      if (!pair[0].ok) {
        location.href = "/login";
        return;
      }
      var account = pair[0].body || {};
      if (pair[1] && Array.isArray(pair[1].apps)) apps = pair[1].apps;
      var libraryRows = (account.library || []).map(function (id) {
        var app = appById(id);
        if (!app) return "";
        return appsMenuRow(appHref(app), iconOf(app), app.title || "App", app.version || "Library");
      }).join("");
      var requests = Array.isArray(account.requests) ? account.requests : [];
      var decryptRows = requests.filter(isDecryptRequest).map(function (item) {
        var note = [item.versionString, item.ready ? "Ready" : (item.status === "queued" ? "Decrypting" : (item.status || "Decrypt"))].filter(Boolean).join(" · ");
        return appsMenuRow(requestHref(item), requestIcon(item), item.trackName || item.query || "App", note);
      }).join("");
      var requestRows = requests.filter(function (item) { return !isDecryptRequest(item); }).map(function (item) {
        var state = item.status === "waiting" ? "Waiting for approval" : (item.status === "queued" ? "Queued" : (item.status || "Requested"));
        var note = [item.versionString, state].filter(Boolean).join(" · ");
        return appsMenuRow(requestHref(item), requestIcon(item), item.trackName || item.query || "App", note);
      }).join("");
      menu.innerHTML =
        appsMenuSection("Library", libraryRows, "No apps in your library.") +
        appsMenuSection("Decrypts", decryptRows, "No decrypts yet.") +
        appsMenuSection("Requests", requestRows, "No requests yet.");
      bindIconFallback(menu);
      markReadyDecryptsSeen(account);
    }).catch(function () {
      if (document.getElementById("appsMenu")) menu.innerHTML = "<p class=\"apps-empty\">Could not load your apps.</p>";
    });
  }
  function homeQuotaText(data) {
    data = data || {};
    if (data.unlimited) return "Unlimited";
    var left = Number(data.freeDecryptsLeft || 0);
    var text = left + " decrypt" + (left === 1 ? "" : "s") + " left";
    if (data.signedIn && data.freeBytesLeft != null) {
      var gb = (Number(data.freeBytesLeft) / (1024 * 1024 * 1024)).toFixed(1).replace(/\.0$/, "");
      text += " · " + gb + " GB";
    }
    return text;
  }

  function paintHeroQuota() {
    var who = $("heroWho");
    var quota = $("heroQuota");
    if (!who || !quota) return;
    refreshLogin().then(function (user) {
      who.textContent = user ? (user.username ? "@" + user.username : (user.firstName || "Account")) : "Guest";
      return fetch("/api/quota", { credentials: "same-origin" }).then(function (res) { return res.json(); }).then(function (data) {
        quota.textContent = homeQuotaText(data);
        if (data && data.signedIn && data.name) who.textContent = data.name;
      });
    }).catch(function () {});
  }

  function paintRegisteredUsers() {
    var slot = $("registeredUsers");
    if (!slot) return;
    fetch("/api/stats").then(function (res) { return res.json(); }).then(function (data) {
      var count = Number(data && (data.visitors != null ? data.visitors : data.registered_users));
      if (!isFinite(count) || count < 0) return;
      var label = count.toLocaleString("en-US");
      var strong = slot.querySelector("strong");
      if (strong) strong.textContent = label;
      else slot.innerHTML = "<strong>" + esc(label) + "</strong> members";
      if (strong && strong.parentNode) {
        var tail = strong.nextSibling;
        if (tail && tail.nodeType === 3) tail.textContent = " members";
      }
    }).catch(function () {});
  }

  function openMenu() {
    closeMenu();
    var menu = document.createElement("div");
    menu.id = "accountMenu";
    menu.className = "menu";
    menu.innerHTML =
      "<a href=\"/requests\">" + uiIcon("bell") + "<span>My requests</span></a>" +
      "<a href=\"/password\">" + uiIcon("pen") + "<span>Change password</span></a>" +
      "<a href=\"/settings\">" + uiIcon("flash-off") + "<span>Settings</span></a>" +
      "<a href=\"/library\">" + uiIcon("library") + "<span>My Library</span></a>" +
      "<a href=\"/upgrade\">" + uiIcon("sparkle") + "<span>Upgrade</span></a>" +
      "<a href=\"/redeem\">" + uiIcon("download") + "<span>Redeem</span></a>" +
      "<button class=\"logout\" type=\"button\" id=\"menuLogout\">" + uiIcon("warning") + "<span>Logout</span></button>";
    document.body.appendChild(menu);
    var logout = document.getElementById("menuLogout");
    if (logout) {
      logout.addEventListener("click", function () {
        fetch("/api/login/logout", { method: "POST", credentials: "same-origin" })
          .then(function () { location.href = "/"; });
      });
    }
  }

  var signedInUser = null;
  var decryptBadgeTimer = 0;

  function seenDecryptMap() {
    var key = "ipalore-seen-decrypts-" + String((signedInUser && signedInUser.id) || "");
    try { return JSON.parse(localStorage.getItem(key) || "{}") || {}; } catch (e) { return {}; }
  }
  function readyDecrypts(account) {
    return ((account && account.requests) || []).filter(function (item) {
      return item && item.ready && item.jobId;
    });
  }
  function paintDecryptBadge(account) {
    var btn = document.querySelector(".apps-btn");
    if (!btn) return;
    var seen = seenDecryptMap();
    var unseen = readyDecrypts(account).filter(function (item) { return !seen[item.jobId]; });
    var badge = btn.querySelector(".apps-badge");
    if (!unseen.length) {
      if (badge) badge.remove();
      btn.setAttribute("aria-label", "Library, decrypts, and requests");
      return;
    }
    if (!badge) {
      badge = document.createElement("i");
      badge.className = "apps-badge";
      badge.setAttribute("aria-hidden", "true");
      btn.appendChild(badge);
    }
    badge.textContent = unseen.length > 9 ? "9+" : String(unseen.length);
    btn.setAttribute("aria-label", unseen.length + (unseen.length === 1 ? " decrypt ready" : " decrypts ready"));
  }
  function markReadyDecryptsSeen(account) {
    if (!signedInUser) return;
    var seen = seenDecryptMap();
    readyDecrypts(account).forEach(function (item) { seen[item.jobId] = 1; });
    try { localStorage.setItem("ipalore-seen-decrypts-" + String(signedInUser.id || ""), JSON.stringify(seen)); } catch (e) {}
    paintDecryptBadge(account);
  }
  function refreshDecryptBadge() {
    if (!signedInUser) return;
    fetch("/api/account", { credentials: "same-origin" })
      .then(function (res) { return res.ok ? res.json() : null; })
      .then(function (account) { if (account) paintDecryptBadge(account); })
      .catch(function () {});
  }
  function startDecryptBadgeWatch() {
    if (decryptBadgeTimer) clearInterval(decryptBadgeTimer);
    refreshDecryptBadge();
    decryptBadgeTimer = setInterval(refreshDecryptBadge, 8000);
  }

  function paintLoginLinks(user) {
    signedInUser = user || null;
    document.querySelectorAll("a.login").forEach(function (link) {
      if (link.closest(".foot")) {
        link.href = user ? "/settings" : "/login";
        link.textContent = user ? "Account" : "Login";
        return;
      }
      if (!user) {
        link.href = "/login";
        link.setAttribute("aria-label", "Login");
        if (!link.querySelector("svg")) link.innerHTML = LOGIN_ICON;
        return;
      }
      var tools = document.createElement("div");
      tools.className = "account-tools";
      var appsButton = document.createElement("button");
      appsButton.type = "button";
      appsButton.className = "apps-btn";
      appsButton.innerHTML = uiIcon("list");
      appsButton.setAttribute("aria-label", "Library, decrypts, and requests");
      appsButton.setAttribute("aria-haspopup", "true");
      appsButton.addEventListener("click", function (event) {
        event.stopPropagation();
        if (document.getElementById("appsMenu")) closeMenu();
        else openAppsMenu();
      });
      var button = document.createElement("button");
      button.type = "button";
      button.className = "account-btn";
      button.innerHTML = avatarHtml(user);
      var photo = button.querySelector("img");
      if (photo) {
        photo.addEventListener("error", function () {
          photo.remove();
          var mark = button.querySelector(".avatar");
          if (mark) mark.textContent = initials(user);
        });
      }
      button.setAttribute("aria-label", "Account");
      button.setAttribute("aria-haspopup", "true");
      button.addEventListener("click", function (event) {
        event.stopPropagation();
        if (document.getElementById("accountMenu")) closeMenu();
        else {
          closeMenu();
          openMenu();
        }
      });
      tools.appendChild(appsButton);
      tools.appendChild(button);
      link.replaceWith(tools);
    });
  }

  function refreshLogin() {
    return fetch("/api/login/me", { credentials: "same-origin" }).then(function (res) {
      return res.json();
    }).then(function (data) {
      var user = data && data.user ? data.user : null;
      paintLoginLinks(user);
      if (user) startDecryptBadgeWatch();
      return user;
    }).catch(function () { return null; });
  }

  function renderLogin() {
    var title = $("loginTitle");
    var hint = $("loginHint");
    var go = $("loginGo");
    var out = $("loginOut");
    var status = $("loginStatus");
    var form = $("passwordLogin");
    refreshLogin().then(function (user) {
      if (user) {
        if (title) title.textContent = loginLabel(user);
        if (hint) hint.textContent = "Signed in with Telegram.";
        if (go) go.hidden = true;
        if (form) form.hidden = true;
        if (out) out.hidden = false;
        return;
      }
      fetch("/api/login/start", { method: "POST", credentials: "same-origin" })
        .then(function (res) { return res.json(); })
        .then(function (data) {
          if (go && data.url) go.href = data.url;
          if (status) status.textContent = "Waiting for @FairDumpBot…";
          var code = data.code;
          var tries = 0;
          var timer = setInterval(function () {
            tries += 1;
            if (tries > 200) {
              clearInterval(timer);
              if (status) status.textContent = "Login expired. Reload to try again.";
              return;
            }
            fetch("/api/login/status?code=" + encodeURIComponent(code), { credentials: "same-origin" })
              .then(function (res) { return res.json().then(function (body) { return { res: res, body: body }; }); })
              .then(function (result) {
                if (result.body && result.body.status === "ok") {
                  clearInterval(timer);
                  location.reload();
                } else if (result.body && result.body.status === "need_channel") {
                  if (status) status.textContent = "Join the channel, then return here. Login finishes after the bot sees you in the channel.";
                  if (go && result.body.joinUrl) go.href = result.body.joinUrl;
                } else if (result.res.status === 404) {
                  clearInterval(timer);
                  if (status) status.textContent = "Login expired. Reload to try again.";
                }
              })
              .catch(function () {});
          }, 1500);
        })
        .catch(function () {
          if (status) status.textContent = "Could not start Telegram login.";
        });
    });
    if (out) {
      out.addEventListener("click", function () {
        fetch("/api/login/logout", { method: "POST", credentials: "same-origin" })
          .then(function () { location.reload(); });
      });
    }
    if (form) {
      form.addEventListener("submit", function (event) {
        event.preventDefault();
        fetch("/api/login/password", {
          method: "POST",
          credentials: "same-origin",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            loginId: ($("loginId") || {}).value || "",
            password: ($("loginPassword") || {}).value || ""
          })
        }).then(function (res) { return res.json().then(function (body) { return { ok: res.ok, body: body }; }); })
          .then(function (result) {
            if (result.ok) location.href = "/";
            else if (result.body && result.body.joinUrl && status) status.textContent = result.body.error || "Join the channel before signing in.";
            else if (status) status.textContent = "Wrong login ID or password.";
          })
          .catch(function () {
            if (status) status.textContent = "Could not sign in.";
          });
      });
    }
  }

  function requireAccount(next) {
    refreshLogin().then(function (user) {
      if (!user) {
        location.href = "/login";
        return;
      }
      next(user);
    });
  }

  function quotaHint(data) {
    data = data || {};
    var decrypts = Number(data.freeDecryptsLeft || 0);
    var bytes = Number(data.freeBytesLeft || 0);
    var gb = (bytes / (1024 * 1024 * 1024)).toFixed(1).replace(/\.0$/, "");
    return decrypts + " decrypt" + (decrypts === 1 ? "" : "s") + " left · " + gb + " GB left · 24 hours";
  }

  function paintRequestStatus() {
    var status = $("requestStatus");
    if (!status) return;
    refreshLogin().then(function (user) {
      if (!user) {
        status.hidden = false;
        status.textContent = "Guests get 1 decrypt a day. Log in for 15.";
        return;
      }
      fetch("/api/account/request-status", { credentials: "same-origin" })
        .then(function (res) { return res.json(); })
        .then(function (data) {
          var bot = data.botAvailable ? "Bot available" : "Bot unavailable";
          var quota = data.unlimited ? "Unlimited decrypts" : quotaHint(data);
          status.hidden = false;
          status.textContent = bot + " · " + quota;
        })
        .catch(function () { status.hidden = true; });
    });
  }

  var decryptPoll = 0;
  var decryptRedirect = false;

  function setBar(id, pct) {
    var bar = $(id);
    if (bar) bar.style.width = Math.max(0, Math.min(100, pct)) + "%";
  }

  function jobReady(job, data) {
    var meta = (job && job.meta) || {};
    return job.status === "completed" || (meta.artifactReady && (data.downloadPath || job.id));
  }

  function stageBars(job) {
    var pct = Number((job.meta && job.meta.progressPercent) || 0);
    var phase = String(job.phase || job.status || "").toLowerCase();
    if (job.status === "completed") return [100, 100, 100];
    if (/save|upload|artifact|fetch|pull/.test(phase) || pct >= 70) {
      return [100, 100, Math.max(8, Math.min(92, pct))];
    }
    if (/decrypt|fairplay|extract/.test(phase) || pct >= 35) {
      return [100, Math.max(8, Math.min(99, pct)), 0];
    }
    return [Math.max(8, pct || 8), 0, 0];
  }

  function showDecryptReady(jobId, data, go) {
    var download = (data && data.downloadPath) || ("/v1/web/decrypt/" + jobId + "/download");
    var appPath = (data && data.appPath) || ("/app?id=" + encodeURIComponent(jobId));
    if ($("decryptBars")) $("decryptBars").hidden = true;
    if ($("decryptLog")) $("decryptLog").hidden = true;
    if ($("decryptReady")) $("decryptReady").hidden = false;
    var link = $("decryptDownload");
    if (link) {
      link.hidden = false;
      link.href = download;
    }
    var open = $("decryptApp");
    if (open) {
      open.hidden = false;
      open.href = appPath;
    }
    paintRequestStatus();
    if (go) location.assign(appPath);
  }

  function showDecryptRun(request) {
    var run = $("decryptRun");
    if (!run || !request || !request.jobId) return;
    run.hidden = false;
    var icon = $("decryptIcon");
    if (icon) {
      icon.src = (request.artworkUrl && String(request.artworkUrl).indexOf("https://") === 0)
        ? request.artworkUrl
        : "/fairdump-icon.png";
    }
    if ($("decryptName")) {
      $("decryptName").textContent = [request.trackName || request.query, request.versionString].filter(Boolean).join(" · ");
    }
    if ($("decryptBars")) $("decryptBars").hidden = false;
    if ($("decryptLog")) {
      $("decryptLog").hidden = false;
      $("decryptLog").textContent = "Queued";
    }
    if ($("decryptReady")) $("decryptReady").hidden = true;
    if ($("decryptDownload")) $("decryptDownload").hidden = true;
    if ($("decryptApp")) $("decryptApp").hidden = true;
    pollDecryptJob(request.jobId);
  }

  function pollDecryptJob(jobId) {
    if (decryptPoll) clearInterval(decryptPoll);
    var sawProgress = false;
    function tick() {
      fetch((signedInUser ? "/api/account/job?id=" : "/api/guest/job?id=") + encodeURIComponent(jobId), { credentials: "same-origin" })
        .then(function (res) {
          return res.json().then(function (body) { return { ok: res.ok, body: body }; });
        })
        .then(function (result) {
          var data = result.body || {};
          if (!result.ok) {
            if ($("decryptLog")) {
              $("decryptLog").hidden = false;
              $("decryptLog").textContent = data.error || "Could not read decrypt progress.";
            }
            return;
          }
          var job = data.job || {};
          var bars = stageBars(job);
          setBar("barDownload", bars[0]);
          setBar("barDecrypt", bars[1]);
          setBar("barSave", bars[2]);
          var logs = Array.isArray(job.logs) ? job.logs : [];
          var lines = logs.slice(-14).map(function (row) {
            return row && row.message ? row.message : "";
          }).filter(Boolean);
          var ready = jobReady(job, data);
          if (!ready) sawProgress = true;
          if ($("decryptLog") && !ready) {
            $("decryptLog").hidden = false;
            $("decryptLog").textContent = lines.join("\n") || (job.meta && job.meta.progressMessage) || "Working";
            $("decryptLog").scrollTop = $("decryptLog").scrollHeight;
          }
          if (ready) {
            clearInterval(decryptPoll);
            decryptPoll = 0;
            var go = decryptRedirect || sawProgress;
            decryptRedirect = false;
            showDecryptReady(jobId, data, go);
          } else if (job.status === "failed" || job.status === "cancelled") {
            clearInterval(decryptPoll);
            decryptPoll = 0;
            decryptRedirect = false;
            if ($("decryptLog")) {
              $("decryptLog").hidden = false;
              $("decryptLog").textContent = (lines.join("\n") || job.error || "Decrypt stopped");
            }
          }
        })
        .catch(function () {
          if ($("decryptLog") && !$("decryptLog").textContent) {
            $("decryptLog").textContent = "Could not read decrypt progress.";
          }
        });
    }
    tick();
    decryptPoll = setInterval(tick, 1500);
  }

  function resumeDecryptRun() {
    refreshLogin().then(function (user) {
      if (!user) return;
      fetch("/api/account", { credentials: "same-origin" }).then(function (res) { return res.json(); }).then(function (account) {
        var latest = (account.requests || []).filter(function (item) { return item && item.jobId; })[0];
        if (latest) showDecryptRun(latest);
      }).catch(function () {});
    });
  }

  var versionState = { query: "", versions: [], selected: "", platform: "iphone" };
  var requestPlatform = "iphone";
  var testflightOs = "iphone";

  function requestPlatformValue() {
    if (requestPlatform === "testflight") return downloadPlatform(testflightOs);
    return downloadPlatform(requestPlatform);
  }

  function paintRequestPlatform() {
    paintPlatformPick($("platformPick"), requestPlatform, function (platform) {
      requestPlatform = platform || "iphone";
      paintRequestPlatform();
    });
    var input = $("requestUrl");
    var example = $("requestExample");
    var label = document.querySelector("label[for='requestUrl']");
    var tfOs = $("testflightOs");
    if (tfOs) tfOs.hidden = requestPlatform !== "testflight";
    if (tfOs) {
      tfOs.querySelectorAll("button").forEach(function (button) {
        button.classList.toggle("on", (button.getAttribute("data-tf-os") || "iphone") === testflightOs);
      });
    }
    if (requestPlatform === "testflight") {
      if (label) label.textContent = testflightOs === "appletv"
        ? "TestFlight tvOS link"
        : (testflightOs === "visionos" ? "TestFlight visionOS link" : "TestFlight link");
      if (input) input.placeholder = "https://testflight.apple.com/join/…";
      if (example) example.textContent = testflightOs === "appletv"
        ? "Example: a TestFlight invite for an Apple TV beta"
        : (testflightOs === "visionos"
          ? "Example: a TestFlight invite for a visionOS beta"
          : "Example: https://testflight.apple.com/join/abcd1234 or a Bundle ID");
    } else if (requestPlatform === "appletv") {
      if (label) label.textContent = "Apple TV app";
      if (input) input.placeholder = "Youtube";
      if (example) example.textContent = "Example: https://apps.apple.com/us/app/youtube/id544007664";
    } else if (requestPlatform === "visionos") {
      if (label) label.textContent = "Vision Pro app";
      if (input) input.placeholder = "Youtube";
      if (example) example.textContent = "Example: https://apps.apple.com/us/app/youtube/id544007664";
    } else if (requestPlatform === "ipad") {
      if (label) label.textContent = "iPad app";
      if (input) input.placeholder = "App Store link or name";
      if (example) example.textContent = "Example: an iPad App Store link or app name";
    } else if (requestPlatform === "watchos") {
      if (label) label.textContent = "Apple Watch app";
      if (input) input.placeholder = "App Store link or name";
      if (example) example.textContent = "Example: a Watch App Store link or app name";
    } else {
      if (label) label.textContent = "App Store URL";
      if (input) input.placeholder = "Youtube";
      if (example) example.textContent = "Example: https://apps.apple.com/us/app/youtube/id544007664";
    }
  }

  function requestVersionNote(row) {
    if (row.isCurrent) return "Current";
    return row.releaseDate ? String(row.releaseDate).slice(0, 10) : "";
  }

  function selectedRequestVersion() {
    return versionState.versions.filter(function (row) {
      return String(row.versionId || row.versionString) === versionState.selected;
    })[0] || null;
  }

  function setRequestVersionMenu(open) {
    var menu = $("requestVersionMenu");
    var button = $("requestVersionBtn");
    if (!menu || !button) return;
    menu.hidden = !open;
    button.setAttribute("aria-expanded", open ? "true" : "false");
    if (open) {
      var selected = menu.querySelector(".on");
      if (selected) selected.scrollIntoView({ block: "nearest" });
    }
  }

  function showVersionPick(query, data) {
    var pick = $("versionPick");
    if (!pick) return;
    versionState.query = query;
    versionState.platform = downloadPlatform(data.platform || requestPlatformValue());
    versionState.versions = Array.isArray(data.versions) ? data.versions : [];
    var current = versionState.versions.filter(function (row) { return row.isCurrent; })[0] || versionState.versions[0];
    versionState.selected = current ? String(current.versionId || current.versionString) : "";
    pick.hidden = false;
    if ($("requestStatus")) {
      $("requestStatus").hidden = false;
      $("requestStatus").textContent = data.unlimited
        ? "Unlimited decrypts"
        : ((Number(data.freeDecryptsLeft || 0)) + " decrypt" + (Number(data.freeDecryptsLeft || 0) === 1 ? "" : "s") + " left · 24 hours");
    }
    if ($("decryptRun")) $("decryptRun").hidden = true;
    var app = data.app || {};
    if ($("versionName")) $("versionName").textContent = app.trackName || query;
    if ($("versionIcon")) {
      $("versionIcon").src = (app.artworkUrl && String(app.artworkUrl).indexOf("https://") === 0)
        ? app.artworkUrl
        : "/fairdump-icon.png";
    }
    renderVersionPage();
  }

  function renderVersionPage() {
    var menu = $("requestVersionMenu");
    var button = $("requestVersionBtn");
    var chosen = selectedRequestVersion();
    if ($("requestVersionCount")) {
      $("requestVersionCount").textContent = versionState.versions.length ? String(versionState.versions.length) : "";
    }
    if ($("requestVersionLabel")) {
      $("requestVersionLabel").textContent = chosen ? (chosen.versionString || "—") : "—";
    }
    if (!menu || !button) return;
    menu.innerHTML = versionState.versions.map(function (item) {
      var key = String(item.versionId || item.versionString);
      var note = requestVersionNote(item);
      var on = key === versionState.selected ? " on" : "";
      var label = note ? (item.versionString + " · " + note) : item.versionString;
      return "<button type=\"button\" role=\"option\" class=\"" + on.trim() + "\" data-version=\"" + esc(key) + "\" aria-selected=\"" + (on ? "true" : "false") + "\"><span>" + esc(label) + "</span></button>";
    }).join("");
    menu.querySelectorAll("button").forEach(function (item) {
      item.addEventListener("click", function () {
        versionState.selected = item.getAttribute("data-version") || "";
        renderVersionPage();
        setRequestVersionMenu(false);
      });
    });
    if (!button.getAttribute("data-bound")) {
      button.setAttribute("data-bound", "1");
      button.addEventListener("click", function (event) {
        event.stopPropagation();
        setRequestVersionMenu(menu.hidden);
      });
      document.addEventListener("click", function (event) {
        if (!menu.hidden && !menu.contains(event.target) && event.target !== button && !button.contains(event.target)) {
          setRequestVersionMenu(false);
        }
      });
    }
    var go = $("requestVersionGo");
    if (go && !go.getAttribute("data-bound")) {
      go.setAttribute("data-bound", "1");
      go.addEventListener("click", function () {
        var row = selectedRequestVersion();
        if (row) queueChosenVersion(String(row.versionId || ""));
      });
    }
  }

  function queueChosenVersion(versionId) {
    var error = $("requestError");
    if (!versionId) return;
    fetch(signedInUser ? "/api/account/request" : "/api/guest/request", {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ query: versionState.query, versionId: versionId, platform: versionState.platform })
    }).then(function (res) {
      return res.json().then(function (body) { return { res: res, body: body }; });
    }).then(function (result) {
      if (!result.res.ok) {
        if (error) {
          error.hidden = false;
          error.textContent = (result.body && result.body.error) || "Could not queue that version.";
        }
        paintRequestStatus();
        return;
      }
      if (!signedInUser && result.body && result.body.status === "download" && safeFile(result.body.file)) {
        if ($("versionPick")) $("versionPick").hidden = true;
        if (error) error.hidden = true;
        if ($("decryptRun")) $("decryptRun").hidden = false;
        if ($("decryptBars")) $("decryptBars").hidden = true;
        if ($("decryptLog")) $("decryptLog").hidden = true;
        if ($("decryptIcon") && $("versionIcon") && $("versionIcon").src) $("decryptIcon").src = $("versionIcon").src;
        if ($("decryptName")) $("decryptName").textContent = ($("versionName") && $("versionName").textContent) || "";
        var ready = $("decryptReady");
        var download = $("decryptDownload");
        if (ready) ready.hidden = false;
        if (download) {
          download.hidden = false;
          download.href = safeFile(result.body.file);
        }
        return;
      }
      if (!signedInUser && result.body && result.body.status === "queued" && result.body.jobId) {
        if ($("versionPick")) $("versionPick").hidden = true;
        showDecryptRun(result.body.request || { jobId: result.body.jobId, trackName: ($("versionName") && $("versionName").textContent) || "", versionString: "" });
        return;
      }
      if ($("versionPick")) $("versionPick").hidden = true;
      if ($("decryptRun")) $("decryptRun").hidden = true;
      if ($("requestVersionMenu")) $("requestVersionMenu").hidden = true;
      paintRequestStatus();
      if (signedInUser && document.querySelector(".apps-btn")) openAppsMenu();
    }).catch(function () {
      if (error) {
        error.hidden = false;
        error.textContent = "Could not queue that version.";
      }
    });
  }

  function renderRequest() {
    var form = $("requestForm");
    var error = $("requestError");
    var input = $("requestUrl");
    var preset = params().get("q") || params().get("id");
    if (input && preset) input.value = preset;
    paintRequestStatus();
    paintRequestPlatform();
    var tfOs = $("testflightOs");
    if (tfOs && !tfOs.getAttribute("data-bound")) {
      tfOs.setAttribute("data-bound", "1");
      tfOs.querySelectorAll("button").forEach(function (button) {
        button.addEventListener("click", function () {
          testflightOs = button.getAttribute("data-tf-os") || "iphone";
          paintRequestPlatform();
        });
      });
    }
    if (!form) return;
    form.addEventListener("submit", function (event) {
      event.preventDefault();
      var query = ((input && input.value) || "").trim();
      if (error) error.hidden = true;
      refreshLogin().then(function (user) {
        if (!query) {
          if (error) {
            error.hidden = false;
            error.textContent = "Paste an App Store URL or app name.";
          }
          return;
        }
        fetch(user ? "/api/account/request" : "/api/guest/request", {
          method: "POST",
          credentials: "same-origin",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ query: query, platform: requestPlatformValue() })
        }).then(function (res) {
          return res.json().then(function (body) { return { res: res, body: body }; });
        }).then(function (result) {
          if (!result.res.ok) {
            if (error) {
              error.hidden = false;
              error.textContent = (result.body && result.body.error) || "Could not find that app.";
            }
            paintRequestStatus();
            return;
          }
          showVersionPick(query, result.body);
        }).catch(function () {
          if (error) {
            error.hidden = false;
            error.textContent = "Could not find that app.";
          }
        });
      });
    });
  }

  function renderLibrary() {
    requireAccount(function () {
      Promise.all([
        fetch("/api/account", { credentials: "same-origin" }).then(function (res) { return res.json(); }),
        fetch("/api/apps").then(function (res) { return res.json(); })
      ]).then(function (pair) {
        var account = pair[0] || {};
        apps = (pair[1] && pair[1].apps) || [];
        var ids = account.library || [];
        var rows = ids.map(function (id) {
          return apps.filter(function (app) { return String(app.id) === String(id); })[0];
        }).filter(Boolean);
        var count = $("libraryCount");
        if (count) count.textContent = "Apps in library: " + rows.length + " apps";
        var grid = $("libraryGrid");
        if (grid) {
          grid.innerHTML = rows.map(function (app) {
            return "<a class=\"card\" href=\"" + esc(appHref(app)) + "\">" + iconTag(app) + "<span><strong>" + esc(app.title || "App") + "</strong><span class=\"meta-line\">" + esc(app.version || "") + "</span></span></a>";
          }).join("");
          bindIconFallback(grid);
        }
        var empty = $("libraryEmpty");
        if (empty) empty.hidden = rows.length > 0;
        var tokenValue = $("tokenValue");
        if (tokenValue && account.libraryToken) tokenValue.textContent = account.libraryToken;
        paintFooter(apps);
      }).catch(function () {
        if ($("libraryEmpty")) {
          $("libraryEmpty").hidden = false;
          $("libraryEmpty").textContent = "Could not load your library.";
        }
      });
    });
    var tokenBtn = $("tokenBtn");
    if (tokenBtn) {
      tokenBtn.addEventListener("click", function () {
        fetch("/api/account/token", { method: "POST", credentials: "same-origin" })
          .then(function (res) { return res.json().then(function (body) { return { ok: res.ok, body: body }; }); })
          .then(function (result) {
            if ($("tokenValue")) $("tokenValue").textContent = result.ok ? (result.body.token || "") : "Could not create a token.";
          }).catch(function () {
            if ($("tokenValue")) $("tokenValue").textContent = "Could not create a token.";
          });
      });
    }
  }

  function requestPageHref(item) {
    var ids = [item && item.appId, item && item.jobId];
    for (var i = 0; i < ids.length; i++) {
      if (ids[i] && appById(ids[i])) return "/app?id=" + encodeURIComponent(ids[i]);
    }
    var title = String((item && (item.trackName || item.query)) || "").toLowerCase();
    var match = title ? apps.filter(function (row) { return String(row.title || "").toLowerCase() === title; })[0] : null;
    return match ? appHref(match) : "";
  }
  function requestStateLabel(item) {
    if (item && item.ready) return "Finished";
    var job = String((item && item.jobStatus) || "").toLowerCase();
    var status = String((item && item.status) || "").toLowerCase();
    if (job === "failed" || job === "cancelled" || status === "failed" || status === "cancelled") return "Failed";
    if (item && item.jobId && !job) return "Stopped";
    if (status === "queued" || job === "running" || job === "queued" || job === "claimed") return "Decrypting";
    if (status === "waiting") return "Waiting";
    if (status === "denied") return "Denied";
    return "Requested";
  }
  function requestStateClass(item) {
    if (item && item.ready) return "completed";
    if (item && item.canRetry) return "failed";
    return String((item && item.status) || "requested").toLowerCase();
  }
  function pushRequestAgain(button) {
    var id = button.getAttribute("data-retry") || "";
    if (!id) return;
    button.disabled = true;
    button.textContent = "Pushing…";
    fetch("/api/account/request-retry", {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ id: id })
    }).then(function (res) {
      return res.json().then(function (body) { return { ok: res.ok, body: body }; });
    }).then(function (result) {
      if (!result.ok) {
        button.disabled = false;
        button.textContent = "Push again";
        button.title = (result.body && result.body.error) || "Could not push that decrypt again.";
        return;
      }
      renderRequests();
    }).catch(function () {
      button.disabled = false;
      button.textContent = "Push again";
    });
  }
  function renderRequests() {
    requireAccount(function () {
      Promise.all([
        fetch("/api/account", { credentials: "same-origin" }).then(function (res) { return res.json(); }),
        apps.length ? Promise.resolve({ apps: apps }) : fetch("/api/apps").then(function (res) { return res.json(); })
      ]).then(function (pair) {
        var account = pair[0] || {};
        if (pair[1] && Array.isArray(pair[1].apps)) apps = pair[1].apps;
        var list = account.requests || [];
        var root = $("requestList");
        if ($("requestsCount")) {
          $("requestsCount").textContent = list.length + (list.length === 1 ? " request" : " requests");
        }
        if (root) {
          root.innerHTML = list.map(function (item) {
            var state = requestStateLabel(item);
            var label = item.trackName || item.query || "Request";
            var version = item.versionString ? String(item.versionString) : "";
            var meta = [platformLabel(item.platform), version, ago(item.at)].filter(Boolean).join(" · ");
            var action = "";
            if (item.ready && item.jobId) {
              action = "<a class=\"request-action\" href=\"/v1/web/decrypt/" + encodeURIComponent(item.jobId) + "/download\">Download</a>";
            } else if (item.canRetry) {
              action = "<button class=\"request-action\" type=\"button\" data-retry=\"" + esc(item.id || "") + "\">Push again</button>";
            }
            var href = requestPageHref(item);
            var open = href
              ? "<a class=\"request-open\" href=\"" + esc(href) + "\">"
              : "<span class=\"request-open\">";
            var close = href ? "</a>" : "</span>";
            return "<div class=\"request-item\">" +
              open +
              "<img data-fallback src=\"" + esc(requestIcon(item)) + "\" alt=\"\">" +
              "<span><strong>" + esc(label) + "</strong><small>" + esc(meta) + "</small></span>" +
              close +
              "<span class=\"request-side\"><em class=\"request-state " + esc(requestStateClass(item)) + "\">" + esc(state) + "</em>" + action + "</span>" +
              "</div>";
          }).join("");
          bindIconFallback(root);
          root.querySelectorAll("[data-retry]").forEach(function (button) {
            button.addEventListener("click", function (event) {
              event.preventDefault();
              event.stopPropagation();
              pushRequestAgain(button);
            });
          });
          root.querySelectorAll(".request-action").forEach(function (link) {
            link.addEventListener("click", function (event) { event.stopPropagation(); });
          });
        }
        if ($("requestsEmpty")) {
          $("requestsEmpty").hidden = list.length > 0;
          $("requestsEmpty").textContent = "No requests found.";
        }
        paintFooter(apps);
      }).catch(function () {
        if ($("requestsEmpty")) {
          $("requestsEmpty").hidden = false;
          $("requestsEmpty").textContent = "Could not load your requests.";
        }
      });
    });
  }

  function settingsRole(status) {
    if (status && status.founder) return "Admin";
    if (status && status.staff) return "Staff";
    return "User";
  }

  function settingsQuota(status) {
    status = status || {};
    if (status.unlimited) return "Unlimited";
    var left = Number(status.freeDecryptsLeft || 0);
    var total = Number(status.freeDecrypts || 0);
    var bytes = Number(status.freeBytesLeft || 0);
    var gb = (bytes / (1024 * 1024 * 1024)).toFixed(1).replace(/\.0$/, "");
    return left + " of " + total + " decrypts left · " + gb + " GB left · 24 hours";
  }

  function renderStaffRequests() {
    var section = $("staffRequests");
    var list = $("staffRequestList");
    if (!section || !list) return;
    fetch("/api/account/user-requests", { credentials: "same-origin" })
      .then(function (res) { return res.json().then(function (body) { return { ok: res.ok, body: body }; }); })
      .then(function (result) {
        if (!result.ok) {
          section.hidden = true;
          return;
        }
        var rows = (result.body && result.body.requests) || [];
        section.hidden = false;
        list.innerHTML = rows.map(function (row) {
          var who = row.guestId ? ("Guest" + (row.ip ? " · " + row.ip : "")) : (row.username ? ("@" + row.username) : ("User " + (row.userId || "")));
          var meta = [who, row.versionString, platformLabel(row.platform), ago(row.at)].filter(Boolean).join(" · ");
          return "<div class=\"staff-request\">" +
            "<span><strong>" + esc(row.trackName || "App") + "</strong><small>" + esc(meta) + "</small></span>" +
            "<span class=\"staff-actions\">" +
              "<button type=\"button\" data-approve=\"" + esc(row.id || "") + "\">Approve</button>" +
              "<button class=\"deny\" type=\"button\" data-deny=\"" + esc(row.id || "") + "\">Deny</button>" +
            "</span>" +
          "</div>";
        }).join("");
        if ($("staffRequestsEmpty")) $("staffRequestsEmpty").hidden = rows.length > 0;
        list.querySelectorAll("[data-approve], [data-deny]").forEach(function (button) {
          button.addEventListener("click", function () {
            var approve = button.hasAttribute("data-approve");
            button.disabled = true;
            fetch("/api/account/user-requests", {
              method: "POST",
              credentials: "same-origin",
              headers: { "Content-Type": "application/json" },
              body: JSON.stringify({
                id: button.getAttribute(approve ? "data-approve" : "data-deny") || "",
                action: approve ? "approve" : "deny"
              })
            }).then(function (res) { return res.json().then(function (body) { return { ok: res.ok, body: body }; }); })
              .then(function (saved) {
                if (!saved.ok) {
                  button.disabled = false;
                  if ($("staffRequestsEmpty")) {
                    $("staffRequestsEmpty").hidden = false;
                    $("staffRequestsEmpty").textContent = (saved.body && saved.body.error) || "Could not update that request.";
                  }
                  return;
                }
                if ($("staffRequestsEmpty")) $("staffRequestsEmpty").textContent = "No user requests waiting.";
                renderStaffRequests();
              }).catch(function () {
                button.disabled = false;
              });
          });
        });
      }).catch(function () {
        section.hidden = true;
      });
  }

  function renderSettings(user) {
    if ($("settingsUser")) $("settingsUser").textContent = loginLabel(user);
    if ($("settingsLoginId") || $("settingsPassword") || $("settingsLibrary") || $("settingsRequests")) {
      Promise.all([
        fetch("/api/account", { credentials: "same-origin" }).then(function (res) { return res.json(); }),
        fetch("/api/account/request-status", { credentials: "same-origin" }).then(function (res) { return res.json(); })
      ]).then(function (pair) {
        var account = pair[0] || {};
        var status = pair[1] || {};
        if ($("settingsLoginId")) $("settingsLoginId").textContent = account.loginId || "—";
        if ($("settingsRole")) $("settingsRole").textContent = settingsRole(status);
        if ($("settingsQuota")) $("settingsQuota").textContent = settingsQuota(status);
        if ($("settingsPassword")) $("settingsPassword").textContent = account.hasPassword ? "Set" : "Not set";
        if ($("settingsLibrary")) $("settingsLibrary").textContent = String((account.library || []).length) + " apps";
        if ($("settingsRequests")) $("settingsRequests").textContent = String((account.requests || []).length);
        if (status.staff || status.founder) renderStaffRequests();
      }).catch(function () {
        if ($("settingsUser")) $("settingsUser").textContent = "Could not load account settings.";
      });
    }
    var form = $("passwordForm");
    if (!form) return;
    fetch("/api/account", { credentials: "same-origin" }).then(function (res) { return res.json(); }).then(function (account) {
      var loginId = account && account.loginId;
      if ($("passwordHint") && loginId) {
        $("passwordHint").textContent = "Use at least 8 characters. Then you can sign in with login ID " + loginId + " and this password.";
      }
    }).catch(function () {});
    form.addEventListener("submit", function (event) {
      event.preventDefault();
      var status = $("passwordStatus");
      fetch("/api/account/password", {
        method: "POST",
        credentials: "same-origin",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ password: ($("newPassword") || {}).value || "" })
      }).then(function (res) { return res.json().then(function (body) { return { ok: res.ok, body: body }; }); })
        .then(function (result) {
          if (!status) return;
          status.textContent = result.ok
            ? "Password saved. You can sign in with your login ID and this password."
            : "Use at least 8 characters.";
          if (result.ok && $("newPassword")) $("newPassword").value = "";
        }).catch(function () {
          if (status) status.textContent = "Could not save that password.";
        });
    });
  }

  function boot() {
    var page = document.body.getAttribute("data-page");
    refreshLogin();
    if (page === "login") {
      renderLogin();
      return;
    }
    bindSearch($("searchForm"), $("searchInput"), page);
    var request = $("requestBtn");
    if (request) {
      request.addEventListener("click", function (event) {
        var q = (($("searchInput") || {}).value || "").trim();
        if (!q) return;
        event.preventDefault();
        location.href = "/request?q=" + encodeURIComponent(q);
      });
    }
    document.addEventListener("click", closeMenu);
    paintPageIcons(page);
    paintRegisteredUsers();
    if (page === "home") paintHeroQuota();
    if (page === "request") renderRequest();
    if (page === "diagnostics") renderDiagnostics();
    if (page === "library") renderLibrary();
    if (page === "requests") renderRequests();
    if (page === "settings" || page === "password") requireAccount(renderSettings);
    if (page === "redeem") requireAccount(function () {});
    if (page === "upgrade") requireAccount(function () {});
    fetch("/api/apps").then(function (res) { return res.json(); }).then(function (data) {
      apps = Array.isArray(data.apps) ? data.apps : [];
      if (page === "home") renderHome();
      else if (page === "apps") renderApps();
      else if (page === "app") renderApp();
      else if (page === "request" || page === "library" || page === "requests" || page === "settings" || page === "password" || page === "upgrade" || page === "redeem" || page === "imsg" || page === "dylibs") paintFooter(apps);
    }).catch(function () {
      var empty = $("empty") || $("recent");
      if (empty) empty.textContent = "Library unavailable.";
    });
    fetch("/api/hit", { method: "POST" }).catch(function () {});
    document.addEventListener("keydown", function (event) {
      if (event.key === "Escape") closePagePopup();
    });
  }

  function renderDiagnostics() {
    var root = $("diagnostics");
    if (!root) return;
    var query = params();
    var id = query.get("id") || "";
    var log = query.get("log") || "";
    var url = "/api/decrypt-diagnostics?" + (log ? "log=" + encodeURIComponent(log) : "id=" + encodeURIComponent(id));
    fetch(url, { credentials: "same-origin" })
      .then(function (res) { return res.json().then(function (body) { return { ok: res.ok, body: body }; }); })
      .then(function (result) {
        var data = result.body || {};
        if (!result.ok) throw new Error(data.error || "No decryption diagnostics are saved for this app.");
        paintDiagnostics(data);
      })
      .catch(function (err) {
        root.innerHTML = "<h1>Decrypt diagnostics</h1><p class=\"hint left\">" + esc(err.message || "No decryption diagnostics are saved for this app.") + "</p>";
      });
  }

  function paintDiagnostics(data) {
    var root = $("diagnostics");
    var binaries = Array.isArray(data.binaries) ? data.binaries : [];
    var firstWithSlices = binaries.findIndex(function (row) { return Array.isArray(row.slices) && row.slices.length; });
    var state = { binary: firstWithSlices >= 0 ? firstWithSlices : 0, slice: 0, page: 0, failedOnly: false, openPage: -1 };
    var crumbs = $("crumbs");
    if (crumbs) {
      crumbs.innerHTML = "<a href=\"/\" aria-label=\"Home\">Home</a><span>›</span><span class=\"here\">Decrypt diagnostics</span>";
    }
    function slicePages(slice) {
      var total = Number(slice.pagesTotal || 0);
      var size = Number(slice.pageSize || 16384);
      var start = Number(slice.cryptoff || 0);
      var failOff = Number(slice.firstFailOff || 0);
      var failKr = Number(slice.firstFailKr || 0);
      var rows = [];
      for (var i = 0; i < total; i++) {
        var off = start + i * size;
        var failed = failKr !== 0 && failOff >= off && failOff < off + size;
        var end = Math.min(off + size, start + Number(slice.cryptsize || 0));
        rows.push({
          index: i,
          offset: off,
          end: end,
          bytes: Math.max(0, end - off),
          failed: failed,
          kr: failed ? failKr : 0
        });
      }
      return rows;
    }
    function shortName(name) {
      var parts = String(name || "binary").split("/").filter(Boolean);
      return parts.length ? parts[parts.length - 1] : "binary";
    }
    function pathHtml(name) {
      return esc(name || "binary").replace(/\//g, "/<wbr>");
    }
    function statusTone(status) {
      var value = String(status || "").toLowerCase();
      if (value === "ok" || value === "pass") return "ok";
      if (value.indexOf("fail") !== -1) return "fail";
      return "plain";
    }
    function changeCard(label, before, after) {
      return "<div class=\"diag-change\"><small>" + esc(label) + "</small><strong>" +
        "<span class=\"diag-before\">" + esc(String(before)) + "</span>" +
        "<span class=\"diag-arrow\">to</span>" +
        "<span class=\"diag-after\">" + esc(String(after)) + "</span>" +
        "</strong></div>";
    }
    function paint() {
      var binary = binaries[state.binary] || { name: "binary", slices: [] };
      var slices = Array.isArray(binary.slices) ? binary.slices : [];
      if (state.slice >= slices.length) state.slice = 0;
      var slice = slices[state.slice] || {};
      var pages = slicePages(slice).filter(function (row) { return !state.failedOnly || row.failed; });
      var pageSize = 60;
      var pageCount = Math.max(1, Math.ceil(pages.length / pageSize));
      if (state.page >= pageCount) state.page = pageCount - 1;
      var shown = pages.slice(state.page * pageSize, state.page * pageSize + pageSize);
      var failedCount = slicePages(slice).filter(function (row) { return row.failed; }).length;
      root.innerHTML =
        "<h1>" + esc(data.title || "Decrypt diagnostics") + "</h1>" +
        "<p class=\"diag-summary\">" + esc(data.version || "Decrypt") + " · " + esc(String(data.pagesOk || 0)) + "/" + esc(String(data.pagesTotal || 0)) + " pages · " + esc(String(data.binaryCount || binaries.length)) + ((data.binaryCount || binaries.length) === 1 ? " binary" : " binaries") + "</p>" +
        "<section class=\"diag-slice\">" +
          "<div class=\"diag-slice-head\"><h2>" + esc(shortName(binary.name)) + "</h2>" +
            "<span class=\"diag-pill " + statusTone(slice.verdict || binary.status) + "\">" + esc(slice.verdict || binary.status || "ok") + "</span></div>" +
          "<p class=\"diag-path\">" + pathHtml(binary.name) + "</p>" +
          (slices.length > 1 ? "<div class=\"diag-slices\">" + slices.map(function (item, index) {
            return "<button type=\"button\" class=\"diag-slicebtn" + (index === state.slice ? " on" : "") + "\" data-slice=\"" + index + "\">Slice " + esc(String(item.index || index)) + "</button>";
          }).join("") + "</div>" : "") +
          (slices.length ? (
            "<div class=\"diag-changes\">" +
              changeCard("Entropy", slice.entropyBefore || 0, slice.entropyAfter || 0) +
              changeCard("Code words", slice.codeWordsBefore === "" || slice.codeWordsBefore == null ? "0" : slice.codeWordsBefore, slice.codeWordsAfter === "" || slice.codeWordsAfter == null ? "0" : slice.codeWordsAfter) +
              "<div class=\"diag-change\"><small>Pages</small><strong><span class=\"diag-after\">" + esc(String(slice.pagesOk || 0)) + "/" + esc(String(slice.pagesTotal || 0)) + "</span></strong></div>" +
              "<div class=\"diag-change\"><small>Changed</small><strong><span class=\"" + (String(slice.changed) === "1" ? "diag-after" : "diag-plain") + "\">" + (String(slice.changed) === "1" ? "Yes" : "No") + "</span></strong></div>" +
            "</div>" +
            "<p class=\"diag-meta\">cryptoff 0x" + Number(slice.cryptoff || 0).toString(16) +
              " · cryptsize 0x" + Number(slice.cryptsize || 0).toString(16) +
              " · " + esc(String(slice.ms || 0)) + " ms</p>" +
            "<div class=\"diag-filter\">" +
              "<button type=\"button\" data-filter=\"all\"" + (!state.failedOnly ? " class=\"on\"" : "") + ">All pages</button>" +
              "<button type=\"button\" data-filter=\"failed\"" + (state.failedOnly ? " class=\"on fail\"" : "") + ">Failed pages" + (failedCount ? " · " + failedCount : "") + "</button>" +
            "</div>" +
            "<div class=\"diag-legend\"><span class=\"ok\">Decrypted</span><span class=\"fail\">Failed</span></div>" +
            "<div class=\"diag-pages\">" + (shown.length ? shown.map(function (row) {
              return "<button type=\"button\" class=\"diag-pagecell " + (row.failed ? "fail" : "ok") + "\" data-page-index=\"" + row.index + "\" aria-label=\"Page " + row.index + ", " + (row.failed ? "failed" : "decrypted") + ", offset 0x" + row.offset.toString(16) + "\">" + row.index + "</button>";
            }).join("") : "<p class=\"hint left\">" + (state.failedOnly ? "No failed pages." : "No pages in this slice.") + "</p>") + "</div>" +
            "<div class=\"diag-pager\">" +
              "<button type=\"button\" class=\"diag-pagebtn\" data-page-step=\"-1\"" + (state.page <= 0 ? " disabled" : "") + ">Previous</button>" +
              "<span class=\"hint\">Page " + (state.page + 1) + " of " + pageCount + "</span>" +
              "<button type=\"button\" class=\"diag-pagebtn\" data-page-step=\"1\"" + (state.page >= pageCount - 1 ? " disabled" : "") + ">Next</button>" +
            "</div>"
          ) : "<p class=\"hint left\">No encrypted slices in this binary.</p>") +
        "</section>" +
        "<div class=\"diag-binaries\">" + binaries.map(function (row, index) {
          var rowSlices = Array.isArray(row.slices) ? row.slices : [];
          var pagesOk = 0;
          var pagesTotal = 0;
          rowSlices.forEach(function (item) {
            pagesOk += Number(item.pagesOk || 0);
            pagesTotal += Number(item.pagesTotal || 0);
          });
          var tone = statusTone(row.status);
          return "<button type=\"button\" class=\"diag-binary" + (index === state.binary ? " on" : "") + "\" data-binary=\"" + index + "\">" +
            "<span class=\"diag-binary-top\"><span class=\"diag-binary-name\">" + esc(shortName(row.name)) + "</span>" +
            "<span class=\"diag-pill " + tone + "\">" + esc(row.status || "ok") + "</span></span>" +
            "<small>" + esc(String(pagesOk)) + "/" + esc(String(pagesTotal)) + " pages · " + esc(String(rowSlices.length)) + (rowSlices.length === 1 ? " slice" : " slices") + "</small></button>";
        }).join("") + "</div>";
      root.querySelectorAll("[data-binary]").forEach(function (button) {
        button.addEventListener("click", function () {
          state.binary = Number(button.getAttribute("data-binary") || 0);
          state.slice = 0;
          state.page = 0;
          paint();
        });
      });
      root.querySelectorAll("[data-slice]").forEach(function (button) {
        button.addEventListener("click", function () {
          state.slice = Number(button.getAttribute("data-slice") || 0);
          state.page = 0;
          paint();
        });
      });
      root.querySelectorAll("[data-filter]").forEach(function (button) {
        button.addEventListener("click", function () {
          state.failedOnly = button.getAttribute("data-filter") === "failed";
          state.page = 0;
          paint();
        });
      });
      root.querySelectorAll("[data-page-step]").forEach(function (button) {
        button.addEventListener("click", function () {
          if (button.disabled) return;
          state.page = Math.max(0, Math.min(pageCount - 1, state.page + Number(button.getAttribute("data-page-step") || 0)));
          paint();
        });
      });
      root.querySelectorAll("[data-page-index]").forEach(function (button) {
        button.addEventListener("click", function () {
          var index = Number(button.getAttribute("data-page-index") || 0);
          var row = slicePages(slice).filter(function (item) { return item.index === index; })[0];
          if (row) openPagePopup(data, binary, slice, row);
        });
      });
    }
    paint();
  }

  function closePagePopup() {
    var open = document.querySelector(".diag-modal");
    if (open) open.remove();
    document.body.classList.remove("diag-lock");
  }

  function popupRow(label, value) {
    if (value === "" || value === null || value === undefined) return "";
    return "<div><dt>" + esc(label) + "</dt><dd>" + esc(String(value)) + "</dd></div>";
  }

  function pagesForSlice(slice) {
    var total = Number(slice.pagesTotal || 0);
    var size = Number(slice.pageSize || 16384);
    var start = Number(slice.cryptoff || 0);
    var failOff = Number(slice.firstFailOff || 0);
    var failKr = Number(slice.firstFailKr || 0);
    var rows = [];
    for (var i = 0; i < total; i++) {
      var off = start + i * size;
      var end = Math.min(off + size, start + Number(slice.cryptsize || 0));
      var failed = failKr !== 0 && failOff >= off && failOff < off + size;
      rows.push({
        index: i,
        offset: off,
        end: end,
        bytes: Math.max(0, end - off),
        failed: failed,
        kr: failed ? failKr : 0
      });
    }
    return rows;
  }

  function openPagePopup(data, binary, slice, row) {
    closePagePopup();
    var hex = function (value) { return "0x" + Number(value || 0).toString(16); };
    var pages = pagesForSlice(slice);
    var modal = document.createElement("div");
    modal.className = "diag-modal";
    modal.setAttribute("role", "dialog");
    modal.setAttribute("aria-modal", "true");
    modal.setAttribute("aria-labelledby", "diagPageTitle");
    modal.innerHTML =
      "<div class=\"diag-sheet\">" +
        "<div class=\"diag-sheet-head\">" +
          "<div>" +
            "<h2 id=\"diagPageTitle\">Page " + esc(String(row.index)) + "</h2>" +
            "<p class=\"diag-sheet-sub\">" + esc(binary.name || "binary") + " · slice " + esc(String(slice.index || 0)) + "</p>" +
          "</div>" +
          "<span class=\"diag-status" + (row.failed ? " fail" : "") + "\">" + (row.failed ? "fail" : "ok") + "</span>" +
          "<button type=\"button\" class=\"diag-close\" aria-label=\"Close\">Close</button>" +
        "</div>" +
        "<div class=\"diag-sheet-body\">" +
          "<div class=\"diag-facts\">" +
            "<div><small>Range</small><strong>" + hex(row.offset) + " to " + hex(row.end) + "</strong></div>" +
            "<div><small>Bytes</small><strong>" + esc(String(row.bytes)) + "</strong></div>" +
            "<div><small>Kern return</small><strong>" + esc(String(row.failed ? row.kr : 0)) + "</strong></div>" +
          "</div>" +
          "<h3>This page</h3>" +
          "<dl class=\"diag-data\">" +
            popupRow("Page", row.index + " of " + pages.length) +
            popupRow("File offset", hex(row.offset)) +
            popupRow("End offset", hex(row.end)) +
            popupRow("Bytes on this page", row.bytes) +
            popupRow("Page size", slice.pageSize) +
            popupRow("Status", row.failed ? "fail" : "ok") +
          "</dl>" +
          "<h3>Slice result</h3>" +
          "<dl class=\"diag-data\">" +
            popupRow("App", data.title || "") +
            popupRow("Version", data.version || "") +
            popupRow("Binary status", binary.status || "") +
            popupRow("CPU", slice.cpu || "") +
            popupRow("CPU subtype", slice.cpuSubtype || "") +
            popupRow("Crypt offset", hex(slice.cryptoff)) +
            popupRow("Crypt size", hex(slice.cryptsize)) +
            popupRow("Crypt ID", slice.cryptid) +
            popupRow("Code signature", (slice.codeSignOff && slice.codeSignSize) ? (slice.codeSignOff + " + " + slice.codeSignSize) : "") +
            popupRow("Mode", slice.mode || "") +
            popupRow("Signature", slice.sig || "") +
            popupRow("mmap", slice.mmap || "") +
            popupRow("mremap", slice.mremap === "" ? "" : slice.mremap) +
            popupRow("mremap errno", slice.mremapErrno || "") +
            popupRow("Pages", String(slice.pagesOk || 0) + "/" + String(slice.pagesTotal || 0)) +
            popupRow("First failure", slice.firstFailKr ? ("kr " + slice.firstFailKr + " at " + hex(slice.firstFailOff)) : "none") +
            popupRow("Changed", slice.changed === "" ? "" : slice.changed) +
            popupRow("Code words", (slice.codeWordsBefore === "" ? "" : slice.codeWordsBefore + " to " + slice.codeWordsAfter)) +
            popupRow("Entropy", (slice.entropyBefore || slice.entropyAfter) ? (slice.entropyBefore + " to " + slice.entropyAfter) : "") +
            popupRow("Time", slice.ms ? (slice.ms + " ms") : "") +
            popupRow("Verdict", slice.verdict || "") +
            popupRow("Legacy verdict", slice.legacyVerdict || "") +
            popupRow("Attempts", slice.attempted || "") +
            popupRow("Fallbacks", slice.fallbacks || "") +
            popupRow("Skipped", slice.skipped || "") +
          "</dl>" +
        "</div>" +
        "<div class=\"diag-sheet-nav\">" +
          "<button type=\"button\" class=\"diag-pagebtn\" data-popup-step=\"-1\"" + (row.index <= 0 ? " disabled" : "") + ">Previous page</button>" +
          "<button type=\"button\" class=\"diag-pagebtn\" data-popup-step=\"1\"" + (row.index >= pages.length - 1 ? " disabled" : "") + ">Next page</button>" +
        "</div>" +
      "</div>";
    modal.addEventListener("click", function (event) {
      var step = event.target && event.target.getAttribute && event.target.getAttribute("data-popup-step");
      if (step) {
        var next = pages[row.index + Number(step)];
        if (next) openPagePopup(data, binary, slice, next);
        return;
      }
      if (event.target === modal || (event.target && event.target.classList.contains("diag-close"))) closePagePopup();
    });
    document.body.appendChild(modal);
    document.body.classList.add("diag-lock");
    var close = modal.querySelector(".diag-close");
    if (close) close.focus();
  }

  boot();
})();
