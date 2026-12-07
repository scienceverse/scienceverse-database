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

  let meta = null, crates = [], vars = null, varsLoading = null, stats = null, statsLoading = null;
  const S = {
    tab: "studies", q: "", src: "", limit: 50,
    // studies: the options chosen in each facet (see FACETS), and one file format
    facets: {}, ext: "", pkg: "",
    // variables
    level: 0, type: 0, role: 0, concept: 0, unit: 0, hasCodes: false, hasLabel: false,
    minN: null, mLo: null, mHi: null,
  };
  const PAGE = { studies: 50, vars: 100 };
  // the kinds of file in crates.json's "kd", and the numbers packed in vars.json's "a"
  const KINDS = ["data", "code", "documentation", "materials", "output"];
  const TYPES = ["", "numeric", "text", "datetime"];
  const ROLES = ["", "measure", "identifier", "condition", "timestamp"];
  const unpack = (a) => ({ level: a % 5, type: Math.floor(a / 5) % 4, role: Math.floor(a / 20) % 5,
    unit: Math.floor(a / 100) % 5, concept: Math.floor(a / 500) });

  // The studies' facets. Within a facet, a study matches when any chosen
  // option holds for it; across facets, all must. Software and formats are
  // told by the files' extensions (crates.json "x").
  const hasExt = (c, xs) => (c.x || []).some((x) => xs.includes(x));
  const byExtensions = (list) => list.map(([key, label, xs]) => ({ key, label, test: (c) => hasExt(c, xs) }));
  const FACETS = [
    { id: "kind", title: "Shares", options: KINDS.map((k, i) => ({ key: k, label: k, test: (c) => !!(c.kd && c.kd[i] > 0) })) },
    { id: "docs", title: "Documentation", options: [
      { key: "readme", label: "a README", test: (c) => !!c.rm },
      { key: "codebook", label: "a codebook file", test: (c) => !!c.cb },
      { key: "labelled", label: "labelled variables", test: (c) => c.cov > 0 }] },
    { id: "analysis", title: "Analysis software", options: byExtensions([
      ["r", "R", ["r", "rmd", "qmd", "rds", "rdata", "rda", "rproj"]],
      ["python", "Python", ["py", "ipynb"]],
      ["spss", "SPSS", ["sav", "zsav", "sps", "spv", "por"]],
      ["stata", "Stata", ["dta", "do", "smcl"]],
      ["sas", "SAS", ["sas", "sas7bdat", "xpt"]],
      ["matlab", "MATLAB", ["m", "mat", "mlx"]],
      ["jasp", "JASP", ["jasp"]],
      ["jamovi", "jamovi", ["omv"]],
      ["mplus", "Mplus", ["inp"]],
      ["stan", "Stan", ["stan"]],
      ["julia", "Julia", ["jl"]]]) },
    { id: "experiment", title: "Experiment software", options: byExtensions([
      ["qualtrics", "Qualtrics", ["qsf"]],
      ["psychopy", "PsychoPy", ["psyexp"]],
      ["inquisit", "Inquisit", ["iqx", "iqjs", "iqdat"]],
      ["eprime", "E-Prime", ["es3", "ebs2", "edat3", "es2", "edat2"]],
      ["opensesame", "OpenSesame", ["osexp"]]]) },
    { id: "data", title: "Data formats", options: byExtensions([
      ["csv", "CSV or TSV", ["csv", "tsv"]],
      ["excel", "Excel or ODS", ["xlsx", "xls", "ods"]],
      ["sav", "SPSS (.sav)", ["sav", "zsav", "por"]],
      ["dta", "Stata (.dta)", ["dta"]],
      ["rdata", "R data", ["rds", "rdata", "rda"]],
      ["json", "JSON", ["json"]],
      ["sasdata", "SAS data", ["sas7bdat", "xpt"]]]) },
    { id: "rows", title: "Largest data table", options: [
      ["lt50", "fewer than 50 rows", 0, 50], ["50", "50 – 199", 50, 200], ["200", "200 – 999", 200, 1000],
      ["1000", "1,000 – 9,999", 1000, 10000], ["10000", "10,000 or more", 10000, Infinity]]
      .map(([key, label, lo, hi]) => ({ key, label, test: (c) => c.N >= lo && c.N < hi })) },
    { id: "cov", title: "Variables a codebook labels", options: [
      ["none", "none", (v) => v === 0], ["some", "fewer than half", (v) => v > 0 && v < 50],
      ["half", "half or more", (v) => v >= 50 && v < 80], ["most", "80% or more", (v) => v >= 80]]
      .map(([key, label, f]) => ({ key, label, test: (c) => c.cov != null && f(c.cov) })) },
    // what the study's code does (scripts/code_features.py; crates.json "mt", "rx")
    { id: "methods", title: "Methods in the code", options: [
      "regression", "correlation", "t-tests", "ANOVA", "mixed models", "chi-square tests", "reliability",
      "mediation and moderation", "SEM and factor analysis", "non-parametric tests", "meta-analysis",
      "Bayesian models", "power analysis", "equivalence tests", "machine learning"]
      .map((m) => ({ key: m, label: m, test: (c) => !!(c.mt && c.mt.includes(m)) })) },
    { id: "code", title: "Code", options: [
      { key: "has", label: "code we could read", test: (c) => !!(c.lg && c.lg.length) },
      { key: "missing", label: "reads a data file the study does not share", test: (c) => c.rx > 0 }] },
    { id: "lic", title: "Licence", options: [
      { key: "known", label: "known", test: (c) => !!c.lic && c.lic !== "unknown" },
      { key: "unknown", label: "unknown", test: (c) => !c.lic || c.lic === "unknown" }] },
  ];
  let byExt = [], topPackages = [];
  const PLACEHOLDER = {
    studies: "Search titles, authors and keywords",
    vars: "Search variable names, labels, questions, concepts and value codes",
  };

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
    // every file format, by the number of studies that share one (the facets'
    // "Any other format")
    const n = {};
    crates.forEach((c) => (c.x || []).forEach((x) => { n[x] = (n[x] || 0) + 1; }));
    byExt = Object.entries(n).filter(([, k]) => k >= 3).sort((a, b) => b[1] - a[1]).slice(0, 120);
    // the packages the studies' code loads, for the package filter's suggestions
    const p = {};
    crates.forEach((c) => (c.pk || []).forEach((x) => { p[x] = (p[x] || 0) + 1; }));
    topPackages = Object.entries(p).filter(([, k]) => k >= 2).sort((a, b) => b[1] - a[1]).slice(0, 400);
    $("level").innerHTML = '<option value="0">Every level</option>' + LEVELS.slice(1).map((l, i) => `<option value="${i + 1}">${l}</option>`).join("");
    $("type").innerHTML = '<option value="0">Every type</option>' + TYPES.slice(1).map((l, i) => `<option value="${i + 1}">${l}</option>`).join("");
    $("role").innerHTML = '<option value="0">Every role</option>' + ROLES.slice(1).map((l, i) => `<option value="${i + 1}">${l}</option>`).join("");
    route();
  }

  // ── studies ─────────────────────────────────────────────────────────────────
  function render() {
    $("tab-studies").setAttribute("aria-selected", S.tab === "studies");
    $("tab-vars").setAttribute("aria-selected", S.tab === "vars");
    $("facets").hidden = S.tab !== "studies";
    $("layout").classList.toggle("no-facets", S.tab !== "studies");
    $("f-vars").hidden = S.tab !== "vars";
    $("q").placeholder = PLACEHOLDER[S.tab];
    if (S.tab === "studies") renderStudies(); else renderVars();
  }

  // whether study c matches the search, the source, the file format and every
  // facet but `skip` (a facet's own counts leave its own choices out)
  function studyMatches(c, ts, skip) {
    if (S.src && c.src !== S.src) return false;
    if (S.ext && !(c.x || []).includes(S.ext)) return false;
    if (S.pkg && !(c.pk || []).some((p) => p.toLowerCase() === S.pkg)) return false;
    for (const f of FACETS) {
      if (f.id === skip) continue;
      const chosen = S.facets[f.id];
      if (chosen && chosen.size && !f.options.some((o) => chosen.has(o.key) && o.test(c))) return false;
    }
    return !ts.length || hit(c._t, ts);
  }

  function renderFacets(ts) {
    const box = $("facets");
    const focus = document.activeElement && box.contains(document.activeElement) ? document.activeElement.id : null;
    const any = FACETS.some((f) => S.facets[f.id] && S.facets[f.id].size) || S.ext || S.pkg;
    box.innerHTML = (any ? '<button class="clear" type="button" id="facet-clear">Clear all filters</button>' : "") +
      FACETS.map((f) => {
        const base = crates.filter((c) => studyMatches(c, ts, f.id));
        const chosen = S.facets[f.id] || new Set();
        const opts = f.options.map((o) => ({ o, n: base.reduce((k, c) => k + (o.test(c) ? 1 : 0), 0) }))
          .filter(({ o, n }) => n > 0 || chosen.has(o.key));
        if (!opts.length) return "";
        return `<div class="facet"><h3>${esc(f.title)}</h3>${opts.map(({ o, n }) => {
          const id = `fc-${f.id}-${o.key}`;
          return `<label class="${n ? "" : "zero"}" for="${id}"><input type="checkbox" id="${id}" data-facet="${f.id}" data-key="${esc(o.key)}"${chosen.has(o.key) ? " checked" : ""}> ${esc(o.label)} <span class="c">${fmtInt(n)}</span></label>`;
        }).join("")}</div>`;
      }).join("") +
      `<div class="facet"><h3>A package the code loads</h3><input class="field" id="pkg" list="pkg-list" placeholder="lme4, lavaan, pandas …" aria-label="A package the code loads" value="${esc(S.pkgShown || "")}">
        <datalist id="pkg-list">${topPackages.map(([p, n]) => `<option value="${esc(p)}">${fmtInt(n)} studies</option>`).join("")}</datalist></div>` +
      `<div class="facet"><h3>Any other file format</h3><select class="field" id="ext" aria-label="A file format">
        <option value="">any</option>${byExt.map(([x, n]) => `<option value="${esc(x)}"${S.ext === x ? " selected" : ""}>.${esc(x)} (${fmtInt(n)})</option>`).join("")}</select></div>`;
    if (focus && $(focus)) {
      const el = $(focus);
      el.focus();
      if (el.tagName === "INPUT" && el.type !== "checkbox") el.setSelectionRange(el.value.length, el.value.length);
    }
  }

  function renderStudies() {
    const ts = terms(S.q);
    renderFacets(ts);
    const list = crates.filter((c) => studyMatches(c, ts));
    $("count").textContent = `${fmtInt(list.length)} of ${fmtInt(crates.length)} studies`;
    if (!list.length) { $("results").innerHTML = '<div class="empty">No study matches. The Variables tab searches variable names, labels, questions and value codes.</div>'; return; }
    $("results").innerHTML = '<div class="list">' + list.slice(0, S.limit).map((c) => {
      const kinds = KINDS.map((k, i) => (c.kd && c.kd[i] ? `<span class="chip k">${fmtInt(c.kd[i])} ${k}</span>` : "")).join("");
      return `
      <a class="study" href="#/s/${esc(c.id)}">
        <h3>${esc(c.t)}</h3>
        ${c.a && c.a.length ? `<div class="who">${esc(c.a.slice(0, 8).join(", "))}${c.a.length > 8 ? ", …" : ""}</div>` : ""}
        <div class="meta"><span class="chip src">${esc(meta.labels[c.src] || c.src)} ${esc(c.key)}</span>
          <span>${fmtInt(c.nf)} files</span>${c.ns ? `<span>${fmtInt(c.ns)} not stored</span>` : ""}
          <span>${fmtInt(c.nt)} data tables</span><span>${fmtInt(c.nv)} variables</span>
          ${c.N != null ? `<span>largest table ${fmtInt(c.N)} rows</span>` : ""}
          ${c.cov != null ? `<span>${c.cov}% labelled</span>` : ""}</div>
        ${kinds ? `<div class="facts-line">${kinds}</div>` : ""}
      </a>`;
    }).join("") + "</div>" + moreButton(list.length);
  }

  // ── variables ───────────────────────────────────────────────────────────────
  async function loadVars() {
    if (vars) return vars;
    if (!varsLoading) varsLoading = getJSON("data/vars.json").then((v) => {
      // texts are numbers into v.L, v.K, v.U, v.D and v.F (build_index.py)
      v._n = v.n.map((s) => s.toLowerCase());
      v._L = v.L.map((s) => s.toLowerCase());
      v._K = v.K.map((s) => s.toLowerCase().replace(/_/g, " "));
      v._D = v.D.map((s) => s.toLowerCase());
      v._a = v.a.map(unpack);
      vars = v;
      $("concept").innerHTML = '<option value="0">Every concept</option>' + v.K.map((k, i) => [k, i]).slice(1)
        .sort((a, b) => a[0].localeCompare(b[0])).map(([k, i]) => `<option value="${i}">${esc(k.replace(/_/g, " "))}</option>`).join("");
      $("unit").innerHTML = '<option value="0">Every unit</option>' + v.U.slice(1).map((u, i) => `<option value="${i + 1}">${esc(u)}</option>`).join("");
      // the statistics, for the N and mean filters and the summary column
      loadStats();
      return v;
    });
    return varsLoading;
  }

  function loadStats() {
    if (!statsLoading) statsLoading = getJSON("data/vars_stats.json").then((s) => {
      stats = s;
      if (S.tab === "vars" && !$("search-view").hidden) renderVars();
      return s;
    }).catch(() => null);
    return statsLoading;
  }

  // which variables hold each search term: in the name, or in a label,
  // question, concept or value code (each text is checked once, not once per
  // variable that has it)
  function termTests(ts) {
    return ts.map((t) => ({
      t,
      L: vars._L.map((s) => s.includes(t)),
      K: vars._K.map((s) => s.includes(t)),
      D: vars._D.map((s) => s.includes(t)),
    }));
  }

  async function renderVars() {
    if (!vars) {
      $("count").textContent = `Loading ${fmtInt(meta.variables)} variables …`;
      $("results").innerHTML = "";
      try { await loadVars(); } catch (e) { $("results").innerHTML = `<div class="empty">The variables could not be loaded (${esc(e.message)}).</div>`; return; }
      if (S.tab !== "vars") return;
    }
    const needStats = S.minN != null || S.mLo != null || S.mHi != null;
    if (needStats && !stats) {
      $("count").textContent = "Loading the variables' statistics …";
      await loadStats();
      if (!stats) { $("results").innerHTML = '<div class="empty">The statistics could not be loaded.</div>'; return; }
    }
    const tests = termTests(terms(S.q));
    const out = [];
    let total = 0;
    const V = vars;
    for (let i = 0; i < V.n.length; i++) {
      const a = V._a[i];
      if (S.level && a.level !== S.level) continue;
      if (S.type && a.type !== S.type) continue;
      if (S.role && a.role !== S.role) continue;
      if (S.concept && a.concept !== S.concept) continue;
      if (S.unit && a.unit !== S.unit) continue;
      if (S.hasCodes && !V.d[i]) continue;
      if (S.hasLabel && !V.l[i]) continue;
      if (S.src && crates[V.c[i]].src !== S.src) continue;
      if (needStats) {
        if (S.minN != null && !(stats.N[i] >= S.minN)) continue;
        if (S.mLo != null && !(stats.m[i] >= S.mLo)) continue;
        if (S.mHi != null && !(stats.m[i] <= S.mHi)) continue;
      }
      let ok = true;
      for (const x of tests) {
        if (!(V._n[i].includes(x.t) || x.L[V.l[i]] || x.L[V.q[i]] || x.K[a.concept] || x.D[V.d[i]])) { ok = false; break; }
      }
      if (!ok) continue;
      total++;
      if (out.length < S.limit) out.push(i);
    }
    $("count").textContent = `${fmtInt(total)} of ${fmtInt(V.n.length)} variables`;
    if (!total) { $("results").innerHTML = '<div class="empty">No variable matches.</div>'; return; }
    $("results").innerHTML = `<div class="table-wrap"><table><thead><tr><th>Variable</th><th>Label or question</th><th>Kind</th><th>N</th><th>Summary</th><th>Study</th><th>File</th></tr></thead><tbody>` +
      out.map((i) => {
        const c = crates[V.c[i]], a = V._a[i];
        const label = V.L[V.l[i]], question = V.L[V.q[i]], codes = V.D[V.d[i]];
        const chips = [LEVELS[a.level], TYPES[a.type], a.role > 1 ? ROLES[a.role] : "", V.K[a.concept].replace(/_/g, " "), V.U[a.unit]]
          .filter(Boolean).map((x) => `<span class="chip">${esc(x)}</span>`).join(" ");
        return `<tr><td class="vn">${esc(V.n[i])}</td>
          <td class="lab">${esc(label)}${question && question !== label ? `<div class="vq">${esc(question)}</div>` : ""}
            ${codes ? `<div class="codes-inline">${esc(codes.length > 160 ? codes.slice(0, 160) + " …" : codes)}</div>` : ""}</td>
          <td>${chips}</td>
          <td class="n">${stats && stats.N[i] != null ? fmtInt(stats.N[i]) : ""}</td>
          <td class="n">${stats ? statSummary(i) : '<span class="muted">…</span>'}</td>
          <td><a href="#/s/${esc(c.id)}/${encodeURIComponent(V.n[i])}">${esc(c.t)}</a></td>
          <td class="path">${esc(V.F[V.f[i]])}</td></tr>`;
      }).join("") + "</tbody></table></div>" + moreButton(total);
  }

  function statSummary(i) {
    const m = stats.m[i], s = stats.s[i], lo = stats.lo[i], hi = stats.hi[i];
    if (m != null) return `M ${fmtNum(m)}${s != null ? ` · SD ${fmtNum(s)}` : ""}`;
    if (lo != null || hi != null) return `${fmtNum(lo)} – ${fmtNum(hi)}`;
    return "";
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
      ${codeSection(d.code)}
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

  // what the study's code does, found with patterns in its code files
  function codeSection(code) {
    if (!code || !code.files) return "";
    const chips = (xs) => xs.map((x) => `<span class="chip">${esc(x)}</span>`).join(" ");
    const kv = (k, v) => (v ? `<dt>${k}</dt><dd>${v}</dd>` : "");
    return `<section><h2>Code</h2><dl class="kv">
      ${kv("Files read", fmtInt(code.files))}
      ${kv("Languages", chips(code.langs || []))}
      ${kv("Methods", chips(code.methods || []))}
      ${kv("Packages", chips(code.packages || []))}
      ${kv("Data files it reads", (code.reads || []).map((r) => `<span class="mono">${esc(r)}</span>`).join(", "))}
      ${kv("Not in the study", (code.missing || []).length ? `<span class="unknown">${(code.missing).map(esc).join(", ")}</span>` : "")}
    </dl><p class="muted" style="font-size:13px;margin:6px 0 0">Found with patterns in the code, not by running it: a call in a comment counts too, and a file name built while the code runs is missed.</p></section>`;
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
  const later = (fn) => { clearTimeout(timer); timer = setTimeout(() => { fn(); S.limit = PAGE[S.tab]; render(); }, 200); };
  const now = (fn) => { fn(); S.limit = PAGE[S.tab]; render(); };
  const numberOf = (el) => (el.value.trim() === "" || !isFinite(Number(el.value)) ? null : Number(el.value));
  $("q").addEventListener("input", (e) => later(() => { S.q = e.target.value; }));
  $("src").addEventListener("change", (e) => now(() => { S.src = e.target.value; }));
  // studies: the facets are drawn anew after each choice, so their events are
  // handled on the column that holds them
  $("facets").addEventListener("change", (e) => {
    const el = e.target;
    if (el.id === "ext") { now(() => { S.ext = el.value; }); return; }
    if (!el.dataset.facet) return;
    now(() => {
      const set = S.facets[el.dataset.facet] || (S.facets[el.dataset.facet] = new Set());
      if (el.checked) set.add(el.dataset.key); else set.delete(el.dataset.key);
    });
  });
  $("facets").addEventListener("click", (e) => {
    if (e.target.id === "facet-clear") now(() => { S.facets = {}; S.ext = ""; S.pkg = ""; S.pkgShown = ""; });
  });
  // the package filter applies as one types (after a pause), on its exact name
  $("facets").addEventListener("input", (e) => {
    if (e.target.id !== "pkg") return;
    const v = e.target.value;
    later(() => { S.pkgShown = v; S.pkg = v.trim().toLowerCase(); });
  });
  // variables
  [["level", "level"], ["type", "type"], ["role", "role"], ["concept", "concept"], ["unit", "unit"]].forEach(([id, key]) =>
    $(id).addEventListener("change", (e) => now(() => { S[key] = Number(e.target.value) || 0; })));
  $("has-codes").addEventListener("change", (e) => now(() => { S.hasCodes = e.target.checked; }));
  $("has-label").addEventListener("change", (e) => now(() => { S.hasLabel = e.target.checked; }));
  $("min-n").addEventListener("input", (e) => later(() => { S.minN = numberOf(e.target); }));
  $("m-lo").addEventListener("input", (e) => later(() => { S.mLo = numberOf(e.target); }));
  $("m-hi").addEventListener("input", (e) => later(() => { S.mHi = numberOf(e.target); }));
  $("tab-studies").addEventListener("click", () => { S.tab = "studies"; S.limit = PAGE.studies; render(); });
  $("tab-vars").addEventListener("click", () => { S.tab = "vars"; S.limit = PAGE.vars; render(); });
  $("results").addEventListener("click", (e) => { if (e.target.closest("[data-more]")) { S.limit += PAGE[S.tab]; render(); } });

  start();
})();
