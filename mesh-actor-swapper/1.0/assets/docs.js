// OGS built-in documentation: search, "Open online" link, current-section highlight, image zoom.
// Plain script, no fetch(): everything must also work from file:// inside the editor.
(function () {
  "use strict";
  var body = document.body;

  // "Open online": only shown on the local copy, when a mirror URL is configured.
  var online = body.getAttribute("data-online");
  var onlineLink = document.getElementById("online");
  if (online && location.protocol === "file:" && onlineLink) {
    onlineLink.href = online + "/" + body.getAttribute("data-page") + ".html" + location.hash;
    onlineLink.hidden = false;
    window.addEventListener("hashchange", function () {
      onlineLink.href = online + "/" + body.getAttribute("data-page") + ".html" + location.hash;
    });
  }

  // Online only: version menu + "outdated version" banner, from <plugin>/versions.json
  // written by publish_docs.py. Layout: <plugin>/<version>/page.html and <plugin>/latest/.
  if (/^https?:$/.test(location.protocol) && window.fetch) {
    var parts = location.pathname.split("/");
    var file = parts.pop() || "index.html";
    var folder = parts.pop();
    var badge = document.getElementById("version");
    fetch("../versions.json", { cache: "no-cache" }).then(function (r) { return r.ok ? r.json() : null; }).then(function (v) {
      if (!v || !v.versions) return;
      var current = folder === "latest" ? v.latest : folder;
      if (badge) {
        var select = document.createElement("select");
        select.className = "version-select";
        select.setAttribute("aria-label", "Documentation version");
        v.versions.forEach(function (id) {
          var o = document.createElement("option");
          o.value = "../" + id + "/" + file;
          o.textContent = "v" + id + (id === v.latest ? " (latest)" : "");
          o.selected = id === current;
          select.appendChild(o);
        });
        (v.legacy || []).forEach(function (l) {
          var o = document.createElement("option");
          o.value = l.url;
          o.textContent = l.label;
          select.appendChild(o);
        });
        select.addEventListener("change", function () {
          var target = select.value;
          if (/^https?:/.test(target)) { window.open(target, "_blank", "noopener"); select.value = "../" + current + "/" + file; }
          else { location.href = target + location.hash; }
        });
        badge.replaceWith(select);
      }
      var banner = document.getElementById("outdated");
      if (banner && current !== v.latest) {
        banner.innerHTML = "You are reading the documentation of version " + current +
          '. <a href="../latest/' + file + '">Go to the latest version (' + v.latest + ")</a>";
        banner.hidden = false;
        document.body.classList.add("has-outdated");
      }
    }).catch(function () {});
  }

  // Search over the generated index (one entry per page section).
  var input = document.getElementById("search");
  var results = document.getElementById("results");
  var index = window.DOCS_INDEX || [];
  var selected = -1;

  function escapeHtml(s) {
    return s.replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; });
  }
  function highlight(text, terms) {
    var out = escapeHtml(text);
    terms.forEach(function (t) {
      out = out.replace(new RegExp("(" + t.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + ")", "ig"), "<mark>$1</mark>");
    });
    return out;
  }
  function snippet(text, terms) {
    var lower = text.toLowerCase(), pos = -1;
    for (var i = 0; i < terms.length && pos < 0; i++) pos = lower.indexOf(terms[i]);
    var start = Math.max(0, pos - 60);
    return (start > 0 ? "…" : "") + text.substr(start, 160) + (text.length > start + 160 ? "…" : "");
  }
  function search(q) {
    var terms = q.toLowerCase().split(/\s+/).filter(function (t) { return t.length > 1; });
    if (!terms.length) return [];
    var hits = [];
    index.forEach(function (e) {
      var title = (e.t || "").toLowerCase(), text = (e.x || "").toLowerCase(), page = (e.h || "").toLowerCase();
      var score = 0;
      for (var i = 0; i < terms.length; i++) {
        var t = terms[i], s = 0;
        if (title.indexOf(t) >= 0) s += 10;
        if (page.indexOf(t) >= 0) s += 3;
        var n = text.split(t).length - 1;
        s += Math.min(n, 5);
        if (!s) return;  // every term must match
        score += s;
      }
      hits.push({ e: e, score: score });
    });
    hits.sort(function (a, b) { return b.score - a.score; });
    return hits.slice(0, 12).map(function (h) { return { e: h.e, terms: terms }; });
  }
  function render(list) {
    selected = -1;
    if (!input.value.trim()) { results.hidden = true; return; }
    if (!list.length) {
      results.innerHTML = '<div class="empty">No results</div>';
    } else {
      results.innerHTML = list.map(function (r) {
        var href = r.e.p + (r.e.a ? "#" + r.e.a : "");
        var where = r.e.a ? escapeHtml(r.e.h) + " › " : "";
        return '<a href="' + href + '"><b>' + where + highlight(r.e.t, r.terms) + "</b><small>" +
          highlight(snippet(r.e.x || "", r.terms), r.terms) + "</small></a>";
      }).join("");
    }
    results.hidden = false;
  }
  if (input) {
    input.addEventListener("input", function () { render(search(input.value)); });
    input.addEventListener("keydown", function (ev) {
      var links = results.querySelectorAll("a");
      if (ev.key === "ArrowDown" || ev.key === "ArrowUp") {
        if (!links.length) return;
        ev.preventDefault();
        selected = (selected + (ev.key === "ArrowDown" ? 1 : -1) + links.length) % links.length;
        links.forEach(function (l, i) { l.classList.toggle("sel", i === selected); });
      } else if (ev.key === "Enter" && links.length) {
        location.href = links[Math.max(selected, 0)].getAttribute("href");
        results.hidden = true;
      } else if (ev.key === "Escape") {
        input.value = ""; results.hidden = true;
      }
    });
    document.addEventListener("click", function (ev) {
      if (!ev.target.closest(".search")) results.hidden = true;
    });
    document.addEventListener("keydown", function (ev) {
      if (ev.key === "/" && document.activeElement !== input) { ev.preventDefault(); input.focus(); }
    });
  }

  // Highlight the current section in the right-hand table of contents.
  var tocLinks = Array.prototype.slice.call(document.querySelectorAll(".toc a"));
  if (tocLinks.length && "IntersectionObserver" in window) {
    var byId = {};
    tocLinks.forEach(function (a) { byId[a.getAttribute("href").slice(1)] = a; });
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (en) {
        if (en.isIntersecting && byId[en.target.id]) {
          tocLinks.forEach(function (a) { a.classList.remove("current"); });
          byId[en.target.id].classList.add("current");
        }
      });
    }, { rootMargin: "0px 0px -70% 0px" });
    Object.keys(byId).forEach(function (id) { var h = document.getElementById(id); if (h) observer.observe(h); });
  }

  // Click an image to see it full size.
  var box = document.getElementById("lightbox");
  if (box) {
    document.querySelectorAll("article img").forEach(function (img) {
      img.addEventListener("click", function () { box.firstElementChild.src = img.src; box.hidden = false; });
    });
    box.addEventListener("click", function () { box.hidden = true; });
    document.addEventListener("keydown", function (ev) { if (ev.key === "Escape") box.hidden = true; });
  }

  // Close the mobile menu after picking a link.
  document.querySelectorAll(".nav a").forEach(function (a) {
    a.addEventListener("click", function () { body.classList.remove("nav-open"); });
  });
})();
