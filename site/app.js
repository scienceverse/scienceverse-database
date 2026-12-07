(function () {
  "use strict";
  const $ = (id) => document.getElementById(id);
  const esc = (s) => String(s == null ? "" : s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const fmtInt = (n) => (n == null ? "–" : Number(n).toLocaleString("en"));
  function fmtNum(x) {
    if (x == null || x === "") return "–";
    const n = Number(x);
    if (!isFinite(n)) return esc(x);
    if (Number.isInteger(n)) return n.toLocaleString("en");
    const a = Math.abs(n);
    if (a !== 0 && (a < 0.001 || a >= 1e7)) return n.toExponential(3);
    return Number(n.toPrecision(4)).toLocaleString("en", { maximumFractionDigits: 4 });
  }
  function fmtSize(b) {
    b = Number(b);
    if (!isFinite(b)) return "–";
    const u = ["B", "KB", "MB", "GB", "TB"]; let i = 0;
    while (b >= 1000 && i < u.length - 1) { b /= 1000; i++; }
    return (i ? b.toFixed(b < 10 ? 1 : 0) : String(b)) + " " + u[i];
  }
  const base = (p) => String(p || "").split("/").pop();
  const terms = (q) => q.toLowerCase().split(/\s+/).filter(Boolean);
  const hit = (text, ts) => ts.every((t) => text.includes(t));
  // a variable's level in vars.json, by number (build_index.py LEVELS)
  const LEVELS = ["", "nominal", "ordinal", "interval", "ratio"];

  // the page of a study at its source
  function sourceLink(src, key) {
    if (src === "psyarxiv") return { href: `https://lakens.github.io/psyarxiv_metacheck/${encodeURIComponent(key)}/`, label: "metacheck report" };
    if (src === "researchbox") return { href: `https://researchbox.org/${encodeURIComponent(key)}`, label: "ResearchBox" };
    return null;
  }

  let meta = null, crates = [], vars = null, varsLoading = null;
  const S = { tab: "studies", q: "", src: "", level: "", hasData: false, limit: 50 };
  const PAGE = { studies: 50, vars: 100 };

  async function getJSON(url) {
    const r = await fetch(url);
    if (!r.ok) throw new Error(`${url}: ${r.status}`);
    return r.json();
  }

  async function start() {
    try {
      [meta, crates] = await Promise.all([getJSON("data/meta.json"), getJSON("data/crates.json")]);
    } catch (e) {
      $("results").innerHTML = `<div class="empty">The index could not be loaded (${esc(e.message)}).</div>`;
      return;
    }
    crates.forEach((c) => { c._t = [c.t, (c.a || []).join(" "), (c.kw || []).join(" "), c.key, c.src].join(" ").toLowerCase(); });
    $("lede").innerHTML = `Search <b>${fmtInt(meta.crates)}</b> studies, <b>${fmtInt(meta.files)}</b> files and <b>${fmtInt(meta.variables)}</b> variables of shared research data.`;
    $("built").textContent = `The index was built on ${meta.built}.`;
    const srcs = Object.keys(meta.sources).sort();
    $("src").innerHTML = '<option value="">Every source</option>' + srcs.map((s) => `<option value="${esc(s)}">${esc(meta.labels[s] || s)} (${fmtInt(meta.sources[s])})</option>`).join("");
    route();
  }

  // ── search ──────────────────────────────────────────────────────────────────
  function render() {
    $("tab-studies").setAttribute("aria-selected", S.tab === "studies");
    $("tab-vars").setAttribute("aria-selected", S.tab === "vars");
    $("level").hidden = S.tab !== "vars";
    if (S.tab === "studies") renderStudies(); else renderVars();
  }

  function renderStudies() {
    const ts = terms(S.q);
    const list = crates.filter((c) => (!S.src || c.src === S.src) && (!S.hasData || c.nv > 0) && (!ts.length || hit(c._t, ts)));
    $("count").textContent = `${fmtInt(list.length)} of ${fmtInt(crates.length)} studies` + (ts.length ? " (titles, authors, keywords)" : "");
    if (!list.length) { $("results").innerHTML = '<div class="empty">No study matches. Try the Variables tab to search variable names and labels.</div>'; return; }
    $("results").innerHTML = '<div class="list">' + list.slice(0, S.limit).map((c) => `
      <a class="study" href="#/s/${esc(c.id)}">
        <h3>${esc(c.t)}</h3>
        ${c.a && c.a.length ? `<div class="who">${esc(c.a.slice(0, 8).join(", "))}${c.a.length > 8 ? ", …" : ""}</div>` : ""}
        <div class="meta"><span class="chip src">${esc(meta.labels[c.src] || c.src)} ${esc(c.key)}</span>
          <span>${fmtInt(c.nf)} files</span>${c.ns ? `<span>${fmtInt(c.ns)} not stored</span>` : ""}
          <span>${fmtInt(c.nt)} data tables</span><span>${fmtInt(c.nv)} variables</span></div>
      </a>`).join("") + "</div>" + moreButton(list.length);
  }

  async function loadVars() {
    if (vars) return vars;
    if (!varsLoading) varsLoading = getJSON("data/vars.json").then((v) => {
      // a label and a file are numbers into v.L and v.F (build_index.py)
      const Ll = v.L.map((s) => s.toLowerCase());
      v._t = v.n.map((n, i) => n.toLowerCase() + " " + Ll[v.l[i]]);
      vars = v;
      return v;
    });
    return varsLoading;
  }

  async function renderVars() {
    if (!vars) {
      $("count").textContent = `Loading ${fmtInt(meta.variables)} variables …`;
      $("results").innerHTML = "";
      try { await loadVars(); } catch (e) { $("results").innerHTML = `<div class="empty">The variables could not be loaded (${esc(e.message)}).</div>`; return; }
      if (S.tab !== "vars") return;
    }
    const ts = terms(S.q);
    const out = [];
    let total = 0;
    for (let i = 0; i < vars.n.length; i++) {
      const c = crates[vars.c[i]];
      if (S.src && c.src !== S.src) continue;
      if (S.level && vars.lv[i] !== LEVELS.indexOf(S.level)) continue;
      if (ts.length && !hit(vars._t[i], ts)) continue;
      total++;
      if (out.length < S.limit) out.push(i);
    }
    $("count").textContent = `${fmtInt(total)} of ${fmtInt(vars.n.length)} variables` + (ts.length ? " (names and labels)" : "");
    if (!total) { $("results").innerHTML = '<div class="empty">No variable matches.</div>'; return; }
    $("results").innerHTML = `<div class="table-wrap"><table><thead><tr><th>Variable</th><th>Label</th><th>Level</th><th>Study</th><th>File</th></tr></thead><tbody>` +
      out.map((i) => {
        const c = crates[vars.c[i]];
        return `<tr><td class="vn">${esc(vars.n[i])}</td><td class="lab">${esc(vars.L[vars.l[i]])}</td>
          <td>${vars.lv[i] ? `<span class="chip">${esc(LEVELS[vars.lv[i]])}</span>` : ""}</td>
          <td><a href="#/s/${esc(c.id)}/${encodeURIComponent(vars.n[i])}">${esc(c.t)}</a></td>
          <td class="path">${esc(vars.F[vars.f[i]])}</td></tr>`;
      }).join("") + "</tbody></table></div>" + moreButton(total);
  }

  function moreButton(total) {
    return total > S.limit ? `<div class="more"><button class="btn" type="button" data-more>Show ${fmtInt(Math.min(PAGE[S.tab], total - S.limit))} more of ${fmtInt(total)}</button></div>` : "";
  }

  // ── a study's page ──────────────────────────────────────────────────────────
  const unknown = (v) => (v === "unknown" ? '<span class="unknown">unknown</span>' : esc(v));

  function varDetail(v, files, cols) {
    const kv = (k, val) => (val == null || val === "" ? "" : `<dt>${k}</dt><dd>${val}</dd>`);
    const f = v.file != null ? files[v.file] : null;
    const about = [kv("Label", esc(v.label)), kv("Question", esc(v.question)), kv("Concept", esc(v.concept)),
      kv("Unit", esc(v.unit)), kv("Level", esc(v.level)), kv("Stored as", esc(v.rep)), kv("Role", esc(v.role)),
      kv("Sheet", esc(v.sheet)), kv("File", f ? `<span class="mono">${esc(f.p)}</span>` : ""),
      kv("Label from", esc(v.label_from)), kv("Quality", esc(v.quality))].join("");
    const s = Object.assign({}, v.stats || {});
    if (v.min != null) s.min = v.min;
    if (v.max != null) s.max = v.max;
    const order = ["n", "n_missing", "mean", "sd", "se", "median", "min", "max", "p25", "p75", "iqr", "skewness", "kurtosis"];
    const keys = Object.keys(s).sort((a, b) => ((order.indexOf(a) + 1) || 99) - ((order.indexOf(b) + 1) || 99));
    const stats = keys.length ? `<div><h4>Statistics</h4><div class="stats">${keys.map((k) => `<div><b>${esc(k === "n_missing" ? "missing" : k)}</b><span>${fmtNum(s[k])}</span></div>`).join("")}</div></div>` : "";
    const codes = v.codes ? `<div><h4>Codes</h4><div class="codes">${v.codes.map(([a, b]) => `<span class="v">${esc(a)}</span><span>${esc(b)}</span>`).join("")}</div></div>` : "";
    let miss = "";
    if (v.missing != null) {
      let m = v.missing;
      try { if (typeof m === "string") m = JSON.parse(m); } catch (e) { /* text */ }
      miss = `<div><h4>Missing-value codes</h4>${m && typeof m === "object" && !Array.isArray(m)
        ? `<div class="codes">${Object.entries(m).map(([a, b]) => `<span class="v">${esc(a)}</span><span>${esc(b)}</span>`).join("")}</div>`
        : `<div class="ex">${esc([].concat(m).join(", "))}</div>`}</div>`;
    }
    const ex = v.examples ? `<div><h4>Example values</h4><div class="ex">${esc(String(v.examples).split(/\s*\|\s*/).join("  ·  "))}</div></div>` : "";
    return `<tr class="vd"><td colspan="${cols}"><div class="vgrid"><div><h4>About</h4><dl class="kv">${about || '<dd class="muted">No description</dd>'}</dl></div>${stats}${codes}${miss}${ex}</div></td></tr>`;
  }

  function summaryOf(v) {
    const s = v.stats || {};
    if (s.mean != null) return `M ${fmtNum(s.mean)}${s.sd != null ? ` · SD ${fmtNum(s.sd)}` : ""}`;
    if (v.codes) return `${v.codes.length} code${v.codes.length > 1 ? "s" : ""}`;
    if (v.min != null || v.max != null) return `${fmtNum(v.min)} – ${fmtNum(v.max)}`;
    if (v.quality === "empty") return '<span class="chip warn">empty</span>';
    return '<span class="muted">–</span>';
  }

  async function showCrate(id, focusVar) {
    $("search-view").hidden = true;
    const view = $("crate-view");
    view.hidden = false;
    view.innerHTML = '<div class="empty">Loading …</div>';
    let d;
    try { d = await getJSON(`data/crate/${encodeURIComponent(id)}.json`); } catch (e) {
      view.innerHTML = `<p><a class="back" href="#">← Back to the search</a></p><div class="empty">This study is not in the index.</div>`;
      return;
    }
    const files = d.files || [], vs = d.variables || [];
    const notStored = files.filter((f) => f.st === false).length;
    const link = sourceLink(d.src, d.key);
    const authors = (d.authors || []).map((a) => a.orcid ? `<a href="${esc(a.orcid)}">${esc(a.name)}</a>` : esc(a.name)).join(", ");
    const fact = (k, v) => `<div class="fact"><b>${k}</b><span>${v}</span></div>`;
    const anySheet = vs.some((v) => v.sheet);
    const cols = 7 + (anySheet ? 1 : 0);
    const st = { q: "", level: "", limit: 200, open: new Set(focusVar ? [focusVar] : []) };
    view.innerHTML = `<article class="crate">
      <p><a class="back" href="#">← Back to the search</a></p>
      <div><div class="meta"><span class="chip src">${esc(d.src_label)} ${esc(d.key)}</span>${d.date ? `<span>described ${esc(d.date)}${d.metacheck ? ` by metacheck ${esc(d.metacheck)}` : ""}</span>` : ""}</div>
        <h1>${esc(d.title)}</h1>
        ${authors ? `<div class="muted">${authors}</div>` : ""}</div>
      <div class="facts">
        ${fact("Files", fmtInt(files.length) + (notStored ? ` <span class="muted">· ${fmtInt(notStored)} not stored</span>` : ""))}
        ${fact("Data tables", fmtInt(files.filter((f) => f.v).length))}
        ${fact("Variables", fmtInt(vs.length))}
        ${fact("Licence", d.licence ? unknown(typeof d.licence === "string" && d.licence.includes("/") ? base(d.licence) : d.licence) : "–")}
        ${d.doi ? fact("Paper", `<a href="${esc(d.doi)}">${esc(d.doi.replace(/^https:\/\/doi.org\//, ""))}</a>`) : ""}
        ${link ? fact("Source", `<a href="${esc(link.href)}">${esc(link.label)}</a>`) : ""}
      </div>
      ${(d.keywords || []).length ? `<div class="meta">${d.keywords.map((k) => `<span class="chip">${esc(k)}</span>`).join("")}</div>` : ""}
      <section><h2>Variables</h2>${vs.length ? `<div class="tools">
          <input class="field" id="cv-q" type="search" placeholder="Search this study's variables" aria-label="Search this study's variables">
          <select class="field" id="cv-level" aria-label="Level"><option value="">Every level</option>${[...new Set(vs.map((v) => v.level).filter(Boolean))].sort().map((l) => `<option>${esc(l)}</option>`).join("")}</select>
          <span class="muted" id="cv-count"></span></div><div class="table-wrap" id="cv-table"></div>` : '<p class="muted">No data table of this study was read.</p>'}</section>
      <section><h2>Files</h2><div class="table-wrap"><table><thead><tr><th>Path</th><th>Kind</th><th>Size</th><th>Rows</th><th>Variables</th><th>In the archive</th></tr></thead><tbody>
        ${files.map((f) => `<tr><td class="path">${esc(f.p)}</td><td>${esc(f.k || "")}</td><td class="n">${fmtSize(f.s)}</td>
          <td class="n">${f.n != null ? fmtInt(f.n) : ""}</td><td class="n">${f.v ? fmtInt(f.v) : ""}</td>
          <td>${f.st === true ? '<span class="chip">stored</span>' : f.st === false ? `<span class="chip warn">not stored</span> <span class="muted">${esc(f.r || "")}</span>` : ""}</td></tr>`).join("")}
      </tbody></table></div></section>
      ${studySection(d.study || [])}
    </article>`;
    window.scrollTo(0, 0);
    if (!vs.length) return;

    const rows = () => {
      const ts = terms(st.q);
      const list = vs.map((v, i) => [v, i]).filter(([v]) => (!st.level || v.level === st.level) &&
        (!ts.length || hit(((v.name || "") + " " + (v.label || "") + " " + (v.question || "")).toLowerCase(), ts)));
      $("cv-count").textContent = `${fmtInt(list.length)} of ${fmtInt(vs.length)}`;
      $("cv-table").innerHTML = list.length ? `<table><thead><tr><th>Variable</th>${anySheet ? "<th>Sheet</th>" : ""}<th>Level</th><th>N</th><th>Missing</th><th>Summary</th><th>Label</th><th>File</th></tr></thead><tbody>` +
        list.slice(0, st.limit).map(([v, i]) => {
          const s = v.stats || {};
          const open = st.open.has(i) || st.open.has(v.name);
          return `<tr class="var" data-i="${i}" aria-expanded="${open}" tabindex="0"><td class="vn">${esc(v.name)}</td>
            ${anySheet ? `<td>${esc(v.sheet || "")}</td>` : ""}<td>${v.level ? `<span class="chip">${esc(v.level)}</span>` : ""}</td>
            <td class="n">${fmtNum(s.n)}</td><td class="n">${s.n_missing ? fmtNum(s.n_missing) : '<span class="muted">0</span>'}</td>
            <td class="n">${summaryOf(v)}</td><td class="lab">${esc(v.label || v.question || "")}</td>
            <td class="path">${v.file != null && files[v.file] ? esc(base(files[v.file].p)) : ""}</td></tr>${open ? varDetail(v, files, cols) : ""}`;
        }).join("") + "</tbody></table>" + (list.length > st.limit ? `<div class="more" style="padding:0 10px"><button class="btn" type="button" id="cv-more">Show more of ${fmtInt(list.length)}</button></div>` : "")
        : '<div class="empty">No variable matches.</div>';
    };
    rows();
    // a link to one variable: that variable opened, in the full list
    if (focusVar) {
      const at = vs.findIndex((v) => v.name === focusVar);
      if (at >= st.limit) { st.limit = at + 1; rows(); }
      const tr = $("cv-table").querySelector(`tr.var[data-i="${at}"]`);
      if (tr) tr.scrollIntoView({ block: "center" });
    }
    $("cv-q").addEventListener("input", (e) => { st.q = e.target.value; st.limit = 200; rows(); });
    $("cv-level").addEventListener("change", (e) => { st.level = e.target.value; st.limit = 200; rows(); });
    const toggle = (tr) => {
      const i = Number(tr.dataset.i), name = vs[i].name;
      if (st.open.has(i) || st.open.has(name)) { st.open.delete(i); st.open.delete(name); } else st.open.add(i);
      rows();
    };
    $("cv-table").addEventListener("click", (e) => {
      if (e.target.closest("#cv-more")) { st.limit += 200; rows(); return; }
      if (e.target.closest("tr.vd")) return;
      const tr = e.target.closest("tr.var");
      if (tr) toggle(tr);
    });
    $("cv-table").addEventListener("keydown", (e) => {
      const tr = e.target.closest && e.target.closest("tr.var");
      if (tr && (e.key === "Enter" || e.key === " ")) { e.preventDefault(); toggle(tr); }
    });
  }

  // how the study was run: the fields the authors are asked to fill in
  function studySection(study) {
    if (!study.length) return "";
    const show = (v) => Array.isArray(v) ? v.map(show).join(", ") : v && typeof v === "object" ? esc(v["@id"] || JSON.stringify(v)) : unknown(v);
    const skip = new Set(["@id", "type", "name"]);
    return `<section><h2>How the study was run</h2><div class="vgrid">${study.map((e) => `<div><h4>${esc(e.name || e["@id"])}</h4><dl class="kv">${
      Object.entries(e).filter(([k]) => !skip.has(k)).map(([k, v]) => `<dt>${esc(k)}</dt><dd>${show(v)}</dd>`).join("") || '<dd class="muted">Nothing recorded</dd>'
    }</dl></div>`).join("")}</div></section>`;
  }

  // ── routing and events ──────────────────────────────────────────────────────
  function route() {
    const m = /^#\/s\/([^/]+)(?:\/(.+))?$/.exec(location.hash);
    if (m) { showCrate(decodeURIComponent(m[1]), m[2] ? decodeURIComponent(m[2]) : null); return; }
    $("crate-view").hidden = true;
    $("search-view").hidden = false;
    render();
  }
  window.addEventListener("hashchange", route);

  let timer = null;
  $("q").addEventListener("input", (e) => { clearTimeout(timer); timer = setTimeout(() => { S.q = e.target.value; S.limit = PAGE[S.tab]; render(); }, 150); });
  $("src").addEventListener("change", (e) => { S.src = e.target.value; S.limit = PAGE[S.tab]; render(); });
  $("level").addEventListener("change", (e) => { S.level = e.target.value; S.limit = PAGE[S.tab]; render(); });
  $("has-data").addEventListener("change", (e) => { S.hasData = e.target.checked; S.limit = PAGE[S.tab]; render(); });
  $("tab-studies").addEventListener("click", () => { S.tab = "studies"; S.limit = PAGE.studies; render(); });
  $("tab-vars").addEventListener("click", () => { S.tab = "vars"; S.limit = PAGE.vars; render(); });
  $("results").addEventListener("click", (e) => { if (e.target.closest("[data-more]")) { S.limit += PAGE[S.tab]; render(); } });

  start();
})();
