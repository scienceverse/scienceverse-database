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
  // "continuous" is interval or ratio; "unknown", "empty" and "constant" are
  // metacheck's own (no level can be told; no values; one value)
  const LEVELS = ["", "nominal", "ordinal", "interval", "ratio", "continuous", "unknown", "empty", "constant"];

  // the page of a study at its source
  const REPORT_SITES = ["psyarxiv", "medrxiv", "socarxiv", "edarxiv", "ecoevorxiv", "metaarxiv", "sportrxiv"];
  function sourceLink(src, key) {
    // a preprint a Metacheck report site checked: its report there
    if (REPORT_SITES.includes(src)) return { href: `https://lakens.github.io/${src}_metacheck/${encodeURIComponent(key)}/`, label: "Metacheck report" };
    if (src === "researchbox") return { href: `https://researchbox.org/${encodeURIComponent(key)}`, label: "ResearchBox" };
    // a Psychological Science article: its id is the DOI's suffix (10.1177/...)
    if (src === "psychsci") return { href: `https://doi.org/10.1177/${encodeURIComponent(key)}`, label: "Article" };
    // a Journal of Cognition article: its id is the DOI's suffix (10.5334/joc.N)
    if (src === "joc") return { href: `https://doi.org/10.5334/${encodeURIComponent(key)}`, label: "Article" };
    // a Collabra: Psychology article: its id is the DOI's suffix (10.1525/collabra.N)
    if (src === "collabra") return { href: `https://doi.org/10.1525/${encodeURIComponent(key)}`, label: "Article" };
    // an Animal Cognition article: "animcog." and the DOI's suffix (10.1007/s10071-...)
    if (src === "animcog" && key.startsWith("animcog.")) return { href: `https://doi.org/10.1007/${encodeURIComponent(key.slice(8))}`, label: "Article" };
    // an Open Mind article: "openmind.opmi" and the DOI's letter and number:
    // opmia00151 is 10.1162/opmi_a_00151 (five digits), opmia347 is 10.1162/opmi.a.347
    if (src === "openmind") {
      const m = /^openmind\.opmi([a-z])(\d+)$/.exec(key);
      if (m) return { href: `https://doi.org/10.1162/${m[2].length === 5 ? `opmi_${m[1]}_${m[2]}` : `opmi.${m[1]}.${m[2]}`}`, label: "Article" };
    }
    return null;
  }

  let meta = null, crates = [], vars = null, varsLoading = null, stats = null, statsLoading = null;
  let works = null, worksLoading = null;
  const S = {
    tab: "studies", q: "", src: "", limit: 50,
    // studies: the options chosen in each facet (see FACETS), and one file format
    facets: {}, ext: "", pkg: "",
    // variables
    level: 0, type: 0, role: 0, concept: 0, unit: 0, shape: 0, hasCodes: false, hasLabel: false,
    minN: null, mLo: null, mHi: null,
    // scales: named instruments, sets named after a topic, or sets without a name
    scKind: "",
    // tasks: named tasks, or tasks without a name of the list of tasks
    tkKind: "",
    // registrations: the registry, the field searched, the kind of study,
    // registered before the start (1, 0 or ""), the years registered, the
    // sample size, and the order
    rgReg: "", rgIn: "", rgKind: "", rgProsp: "", rgY0: null, rgY1: null, rgN0: null, rgN1: null, rgSort: "",
    // the group listed: 1 preregistrations, 2 other registrations
    rgGrp: "1",
  };
  const PAGE = { studies: 50, vars: 100, code: 30, refs: 50, scales: 50, tasks: 50, regs: 50 };
  // the kinds of file in crates.json's "kd", and the numbers packed in vars.json's "a"
  const KINDS = ["data", "code", "documentation", "materials", "output"];
  const TYPES = ["", "numeric", "text", "datetime"];
  const ROLES = ["", "measure", "identifier", "condition", "timestamp", "design"];
  // the room each part takes in "a", in this order, the concept last
  // (build_index.py PACK)
  const PACK = [["level", 10], ["type", 4], ["role", 8], ["unit", 5], ["shape", 20]];
  const unpack = (a) => {
    const o = {};
    for (const [part, room] of PACK) { o[part] = a % room; a = Math.floor(a / room); }
    o.concept = a;
    return o;
  };

  // The studies' facets. Within a facet, a study matches when any chosen
  // option holds for it; across facets, all must. Software and formats are
  // told by the files' extensions (crates.json "x").
  const hasExt = (c, xs) => (c.x || []).some((x) => xs.includes(x));
  const byExtensions = (list) => list.map(([key, label, xs]) => ({ key, label, test: (c) => hasExt(c, xs) }));
  // the repositories a study's files were downloaded from (crates.json "rp";
  // build_index.py REPO_HOSTS and REPO_DOIS)
  const REPOS = ["GitHub", "OSF", "Zenodo", "ResearchBox", "figshare", "GitLab", "Dataverse", "Dryad", "Mendeley Data", "PsychArchives", "other"];
  const FACETS = [
    { id: "repo", title: "Repository", options: REPOS.map((r) => ({ key: r, label: r === "other" ? "another repository" : r, test: (c) => !!(c.rp && c.rp.includes(r)) })) },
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
      { key: "missing", label: "reads a data file the study does not share", test: (c) => c.rx > 0 },
      { key: "unnamed", label: "loads an R package its references do not name", test: (c) => c.pu > 0 }] },
    // the scales metacheck found in the data (crates.json "sc", "scn", "fr")
    { id: "scales", title: "Scales", options: [
      { key: "has", label: "a scale in the data", test: (c) => c.sc > 0 },
      { key: "named", label: "a named instrument", test: (c) => c.scn > 0 },
      { key: "free", label: "rating columns in no scale", test: (c) => c.fr > 0 }] },
    // the experimental tasks metacheck found in the trial-level data (crates.json "tk", "tkn")
    { id: "tasks", title: "Tasks", options: [
      { key: "has", label: "a task in the data", test: (c) => c.tk > 0 },
      { key: "named", label: "a named task", test: (c) => c.tkn > 0 }] },
    // the works the study's paper cites (crates.json "nr")
    { id: "refs", title: "References", options: [
      { key: "has", label: "a reference list", test: (c) => c.nr > 0 }] },
    { id: "lic", title: "Licence", options: [
      { key: "known", label: "known", test: (c) => !!c.lic && c.lic !== "unknown" },
      { key: "unknown", label: "unknown", test: (c) => !c.lic || c.lic === "unknown" }] },
  ];
  let byExt = [], topPackages = [];
  const PLACEHOLDER = {
    studies: "Search titles, authors and keywords",
    vars: "Search variable names, labels, questions, concepts and value codes",
    code: "Search the code: lmer, brm*, \"read csv\" …",
    refs: "Search the works the studies cite: title, author, journal, year or DOI",
    scales: "Search scale names, items and answers: a word whole, panas* as a prefix, \"strongly agree\" as a phrase",
    tasks: "Search task names, software, columns and conditions: a word whole, stroop* as a prefix, \"go nogo\" as a phrase",
    regs: "Search preregistrations and registrations: titles, hypotheses, variables, analyses, conditions, outcomes, sponsors or a number",
  };

  // (asked of the server each time, so that the index's files are of one
  // build of the site: GitHub Pages lets a browser keep them 10 minutes)
  async function getJSON(url) {
    const r = await fetch(url, { cache: "no-cache" });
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
    $("lede").textContent = `${fmtInt(meta.crates)} studies, ${fmtInt(meta.variables)} variables`;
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
    $("tab-code").setAttribute("aria-selected", S.tab === "code");
    $("tab-refs").setAttribute("aria-selected", S.tab === "refs");
    $("tab-scales").setAttribute("aria-selected", S.tab === "scales");
    $("tab-tasks").setAttribute("aria-selected", S.tab === "tasks");
    $("tab-regs").setAttribute("aria-selected", S.tab === "regs");
    $("facets").hidden = S.tab !== "studies";
    $("layout").classList.toggle("no-facets", S.tab !== "studies");
    $("f-vars").hidden = S.tab !== "vars";
    $("f-code").hidden = S.tab !== "code";
    $("f-refs").hidden = S.tab !== "refs";
    $("f-scales").hidden = S.tab !== "scales";
    $("f-tasks").hidden = S.tab !== "tasks";
    $("f-regs").hidden = S.tab !== "regs";
    // (the sources are those of the studies; the registrations have registries)
    $("src").hidden = S.tab === "code" || S.tab === "regs";
    $("q").placeholder = PLACEHOLDER[S.tab];
    if (S.tab === "studies") renderStudies(); else if (S.tab === "vars") renderVars();
    else if (S.tab === "refs") renderRefs(); else if (S.tab === "scales") renderScales();
    else if (S.tab === "tasks") renderTasks(); else if (S.tab === "regs") renderRegs(); else renderCode();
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
          <span>${fmtInt(c.nf)} files</span>${c.nd ? `<span>${fmtInt(c.nd)} not downloaded</span>` : ""}${c.ns ? `<span>${fmtInt(c.ns)} not stored</span>` : ""}
          <span>${fmtInt(c.nt)} data tables</span><span>${fmtInt(c.nv)} variables</span>
          ${c.N != null ? `<span>largest table ${fmtInt(c.N)} rows</span>` : ""}
          ${c.cov != null ? `<span>${c.cov}% labelled</span>` : ""}
          ${c.nr ? `<span>${fmtInt(c.nr)} references</span>` : ""}
          ${c.sc ? `<span>${fmtInt(c.sc)} scale${c.sc > 1 ? "s" : ""}${c.scn ? `, ${fmtInt(c.scn)} named` : ""}</span>` : ""}
          ${c.tk ? `<span>${fmtInt(c.tk)} task${c.tk > 1 ? "s" : ""}${c.tkn ? `, ${fmtInt(c.tkn)} named` : ""}</span>` : ""}</div>
        ${kinds ? `<div class="facts-line">${kinds}</div>` : ""}
      </a>`;
    }).join("") + "</div>" + moreButton(list.length);
  }

  // ── variables ───────────────────────────────────────────────────────────────
  // vars.json and vars_stats.json are in the EOSC container (too large for
  // GitHub Pages with the rest of the site), compressed and sent with
  // "Content-Encoding: gzip", so the browser unpacks them; the build puts them
  // on the release code-index, and the EOSC computer copies them there
  // (scienceverse/snapshots, registries/eosc/site_code.sh). Their description
  // names both files of one build; it is read once, so that the statistics
  // are always those of the variables loaded.
  const VARS_JSON = "https://s3.eu-1.iaas.open-science-cloud.ec.europa.eu/metacheck/site-vars/vars.json";
  let varsDesc = null;
  const varsFiles = () => varsDesc || (varsDesc = getJSON(VARS_JSON).catch((e) => { varsDesc = null; throw e; }));
  async function loadVars() {
    if (vars) return vars;
    if (!varsLoading) varsLoading = varsFiles().then((d) => getJSON(d.vars)).then((v) => {
      // texts are numbers into v.L, v.K, v.U, v.D and v.F (build_index.py)
      v._n = v.n.map((s) => s.toLowerCase());
      v._L = v.L.map((s) => s.toLowerCase());
      v._K = v.K.map((s) => s.toLowerCase().replace(/_/g, " "));
      v._D = v.D.map((s) => s.toLowerCase());
      v._a = v.a.map(unpack);
      // each study of the variables (c: a place in I, the studies' ids), found
      // by its id in crates.json, which can be of another build; an index
      // without I has the places of this build's crates.json
      v._cr = v.I ? v.I.map((id) => crateById(id) || { id, t: id, src: null }) : crates;
      vars = v;
      $("concept").innerHTML = '<option value="0">Every concept</option>' + v.K.map((k, i) => [k, i]).slice(1)
        .sort((a, b) => a[0].localeCompare(b[0])).map(([k, i]) => `<option value="${i}">${esc(k.replace(/_/g, " "))}</option>`).join("");
      $("unit").innerHTML = '<option value="0">Every unit</option>' + v.U.slice(1).map((u, i) => `<option value="${i + 1}">${esc(u)}</option>`).join("");
      // the shape of the values (an index built before metacheck 0.5.2 has none)
      const shapes = (v.S || [""]).map((k, i) => [k, i]).slice(1).sort((a, b) => a[0].localeCompare(b[0]));
      $("shape").innerHTML = '<option value="0">Every shape of values</option>' + shapes.map(([k, i]) => `<option value="${i}">${esc(k)}</option>`).join("");
      $("shape").hidden = !shapes.length;
      // the statistics, for the N and mean filters and the summary column
      loadStats();
      return v;
    });
    return varsLoading;
  }

  function loadStats() {
    if (!statsLoading) statsLoading = varsFiles().then((d) => getJSON(d.stats)).then((s) => {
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
      if (S.shape && a.shape !== S.shape) continue;
      if (S.hasCodes && !V.d[i]) continue;
      if (S.hasLabel && !V.l[i]) continue;
      if (S.src && V._cr[V.c[i]].src !== S.src) continue;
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
        const c = V._cr[V.c[i]], a = V._a[i];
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
    // without a mean: the most frequent value, and how often it occurs
    if (stats.mo && stats.mo[i] != null) return modeSummary(stats.mo[i], stats.mn[i]);
    if (lo != null || hi != null) return `${fmtNum(lo)} – ${fmtNum(hi)}`;
    return "";
  }

  function modeSummary(value, n) {
    const text = String(value);
    return `<span class="muted">most frequent</span> ${esc(text.length > 24 ? text.slice(0, 24) + " …" : text)}${n != null ? ` <span class="muted">(${fmtInt(n)})</span>` : ""}`;
  }

  // ── code ────────────────────────────────────────────────────────────────────
  // The code's full-text index is an SQLite database in chunks
  // (code.<tag>.sqlite3.000.png, ...; scripts/build_code_db.py). sql.js-httpvfs
  // queries it in a worker and fetches only the pages a query needs. It is not
  // on GitHub Pages, which allows sites of at most 1 GB: the nightly build puts
  // it on the release "code-index", and the EOSC computer copies it from there
  // to the public container metacheck, folder site-code/, with code.json last
  // (scienceverse/snapshots, registries/eosc/site_code.sh). That copy may be a
  // build older than this page's list of studies, so a code file's study is
  // looked up by its id (`sid`), not by its place in crates.json.
  const CODE_JSON = "https://s3.eu-1.iaas.open-science-cloud.ec.europa.eu/metacheck/site-code/code.json";
  let crateIds = null, crateIdsOf = null;
  function crateById(id) {
    if (crateIdsOf !== crates) { crateIds = new Map(crates.map((c) => [c.id, c])); crateIdsOf = crates; }
    return crateIds.get(id);
  }
  function loadScript(src) {
    return new Promise((ok, fail) => {
      const s = document.createElement("script");
      s.src = src; s.onload = ok; s.onerror = () => fail(new Error(`${src} could not be loaded`));
      document.head.appendChild(s);
    });
  }
  // A database of the index that the page queries in the browser (the code,
  // the scales), as its file `cfgUrl` describes: `open()` starts its worker
  // (and runs `onOpen` with it once), `query()` runs a query, `config()`
  // gives the description it was opened with. Its chunks have new names at
  // each build of the site (build_code_db.py content_tag()), so a page opened
  // before a build finds them gone rather than reading the new database's
  // pages mixed with the old. The worker fetches the chunks with synchronous
  // requests, which a passing network error ends without a retry, and a
  // worker whose read failed cannot be used again. So after a failed
  // download the description is fetched again: when it names other chunks,
  // the site was rebuilt and the page must be reloaded (its list of studies
  // is the old one too); else the query is run again, up to twice, with a
  // new worker. A failed opening is not kept, so the next query tries again.
  function sqlDb(cfgUrl, onOpen) {
    let db = null, loading = null, cfg = null;
    async function open() {
      if (db) return db;
      if (!loading) loading = (async () => {
        const c = await getJSON(cfgUrl);
        if (cfg && c.urlPrefix !== cfg.urlPrefix) throw new Error(UPDATED);
        await loadScript("vendor/sql.js-httpvfs/index.js");
        const config = Object.assign({}, c, { urlPrefix: new URL(c.urlPrefix, location.href).href });
        const worker = await window.createDbWorker([{ from: "inline", config }],
          new URL("vendor/sql.js-httpvfs/sqlite.worker.js", location.href).href,
          new URL("vendor/sql.js-httpvfs/sql-wasm.wasm", location.href).href);
        cfg = c;
        if (onOpen) await onOpen(worker);
        db = worker;
        return worker;
      })();
      loading.catch(() => { loading = null; });
      return loading;
    }
    async function query(sql, args) {
      for (let attempt = 0; ; attempt++) {
        try {
          return await (await open()).db.query(sql, args);
        } catch (e) {
          const msg = String(e && e.message || e);
          if (msg === UPDATED || !/doXHR|Couldn't load|Failed to load|NetworkError|network/i.test(msg)) throw e;
          db = null; loading = null;
          const now = await getJSON(cfgUrl).catch(() => null);
          if (now && cfg && now.urlPrefix !== cfg.urlPrefix) throw new Error(UPDATED);
          if (attempt >= 2) throw e;
        }
      }
    }
    async function config() { await open(); return cfg; }
    return { open, query, config };
  }
  const UPDATED = "The site was updated while this page was open; reload the page to search again.";
  // the message for a failed search: the site's update as it is, else `what`
  // with the error
  const failed = (what, e) => (e && e.message === UPDATED ? esc(UPDATED) : `${what} (${esc(e && e.message || e)}).`);
  const codeDb = sqlDb(CODE_JSON, async (worker) => {
    const langs = await worker.db.query("SELECT lang, count(*) AS n FROM files GROUP BY lang ORDER BY n DESC");
    $("code-lang").innerHTML = '<option value="">Every language</option>' + langs.map((l) => `<option value="${esc(l.lang)}">${esc(l.lang)} (${fmtInt(l.n)})</option>`).join("");
    $("code-lang").value = S.codeLang || "";
  });
  const openCodeDb = () => codeDb.open();
  const codeQuery = (sql, args) => codeDb.query(sql, args);

  // the search as FTS5 reads it: each word or "phrase" quoted (a phrase
  // without its closing quotation mark runs to the end), a word's own * kept
  // as a prefix search; AND, OR and NOT are passed on between two words, and
  // elsewhere searched for as words, where FTS5 would refuse them
  function ftsQuery(q) {
    const quote = (w) => '"' + w.replace(/"/g, '""') + '"';
    const parts = (q.match(/"[^"]*("|$)|\S+/g) || []).map((p) => {
      if (/^(AND|OR|NOT)$/.test(p)) return { op: p };
      if (p.startsWith('"')) {
        const w = p.slice(1, p.length > 1 && p.endsWith('"') ? -1 : undefined).trim();
        return w ? { term: quote(w) } : null;
      }
      const star = p.endsWith("*");
      const w = star ? p.slice(0, -1) : p;
      return w ? { term: quote(w) + (star ? "*" : "") } : null;
    }).filter(Boolean);
    return parts.map((t, i) => t.term
      || (i > 0 && parts[i - 1].term && parts[i + 1] && parts[i + 1].term ? t.op : quote(t.op))).join(" ");
  }

  // a zstd-compressed JSON file of the index (build_index.py write_detail)
  async function getZst(url) {
    if (!window.fzstd) await loadScript("vendor/fzstd/index.js");
    const r = await fetch(url);
    if (!r.ok) throw new Error(`${url}: ${r.status}`);
    return JSON.parse(new TextDecoder().decode(window.fzstd.decompress(new Uint8Array(await r.arrayBuffer()))));
  }

  // the texts of the results: blocks of zstd-compressed JSON lists
  // (blocks-<tag>/<n>.zst beside the index), each fetched once
  const blockCache = {};
  async function textOf(block, part) {
    if (!blockCache[block]) blockCache[block] = (async () => {
      if (!window.fzstd) await loadScript("vendor/fzstd/index.js");
      // (the blocks of the database the results came from)
      const cfg = await codeDb.config();
      const r = await fetch(`${cfg.blocks}${block}.zst`);
      if (!r.ok) throw new Error(`block ${block}: ${r.status}`);
      const raw = window.fzstd.decompress(new Uint8Array(await r.arrayBuffer()));
      return JSON.parse(new TextDecoder().decode(raw));
    })();
    return (await blockCache[block])[part] || "";
  }

  // the words and phrases of a search, for marking them in a text; a word is
  // letters and digits, as in the code index (so lmer is marked in my_lmer,
  // and my_lmer as the phrase my lmer)
  function searchTerms(q) {
    return (q.match(/"[^"]*"|\S+/g) || []).filter((p) => !/^(AND|OR|NOT)$/.test(p)).map((p) => {
      const star = !p.startsWith('"') && p.endsWith("*");
      const words = (p.startsWith('"') ? p.slice(1, -1) : star ? p.slice(0, -1) : p)
        .split(/[^\p{L}\p{N}]+/u).filter(Boolean).map((w) => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
      return words.length ? words.join("[^\\p{L}\\p{N}]+") + (star ? "[\\p{L}\\p{N}]*" : "") : null;
    }).filter(Boolean);
  }
  function markRegex(q) {
    const t = searchTerms(q);
    return t.length ? new RegExp(`(?<![\\p{L}\\p{N}])(?:${t.join("|")})(?![\\p{L}\\p{N}])`, "giu") : null;
  }
  const markIn = (text, rx) => rx ? esc(text).replace(new RegExp(rx.source, rx.flags), (m) => `<mark>${m}</mark>`) : esc(text);
  // the lines around the first match, with the matches marked
  function snippetOf(text, rx) {
    const lines = text.split(/\r?\n/);
    let at = rx ? lines.findIndex((l) => { rx.lastIndex = 0; return rx.test(l); }) : 0;
    if (at < 0) at = 0;
    const from = Math.max(0, at - 2), to = Math.min(lines.length, at + 4);
    return (from > 0 ? "…\n" : "") + lines.slice(from, to).map((l) => markIn(l.length > 240 ? l.slice(0, 240) + " …" : l, rx)).join("\n") + (to < lines.length ? "\n…" : "");
  }

  let codeSeq = 0;
  async function renderCode() {
    const q = ftsQuery(S.q.trim());
    const seq = ++codeSeq;
    if (!q) {
      $("count").textContent = meta.code_files ? `Search ${fmtInt(meta.code_files)} code files.` : "";
      $("results").innerHTML = '<div class="empty">Type a function, package or any word of code, such as <span class="mono">lmer</span>, <span class="mono">brm*</span> or <span class="mono">"read csv"</span>.</div>';
      openCodeDb().catch(() => {});
      return;
    }
    $("count").textContent = "Searching the code …";
    let hits, total;
    try {
      const langCond = S.codeLang ? " AND rowid IN (SELECT text FROM files WHERE lang = ?)" : "";
      const args = S.codeLang ? [q, S.codeLang] : [q];
      hits = await codeQuery(`SELECT rowid AS t FROM code WHERE code MATCH ?${langCond} ORDER BY rank LIMIT ${S.limit}`, args);
      total = await codeQuery(`SELECT count(*) AS n FROM code WHERE code MATCH ?${langCond}`, args);
    } catch (e) {
      if (seq !== codeSeq) return;
      $("count").textContent = "";
      $("results").innerHTML = `<div class="empty">${failed("The search could not be run", e)}</div>`;
      return;
    }
    if (seq !== codeSeq) return;
    const n = total[0].n;
    if (!n) { $("count").textContent = "No code matches."; $("results").innerHTML = ""; return; }
    const ids = hits.map((h) => h.t);
    let files;
    try {
      files = await codeQuery(`SELECT text, study, sid, path, lang, block, part FROM files WHERE text IN (${ids.map(() => "?").join(",")})`, ids);
    } catch (e) {
      if (seq !== codeSeq) return;
      $("results").innerHTML = `<div class="empty">${failed("The search could not be run", e)}</div>`;
      return;
    }
    if (seq !== codeSeq) return;
    const byText = {};
    files.forEach((f) => (byText[f.text] = byText[f.text] || []).push(f));
    $("count").textContent = `${fmtInt(n)} code files match${n > S.limit ? `; the ${fmtInt(Math.min(S.limit, n))} that match best` : ""}`;
    $("results").innerHTML = '<div class="list">' + hits.map((h) => {
      const fs = byText[h.t] || [];
      const f = fs[0] || {};
      const c = crateById(f.sid) || { t: f.sid, id: f.sid };
      const others = fs.length > 1 ? `<span class="muted">the same file also in ${fmtInt(fs.length - 1)} other ${fs.length > 2 ? "places" : "place"}: ${fs.slice(1, 4).map((o) => esc((crateById(o.sid) || {}).key || o.sid)).join(", ")}${fs.length > 4 ? ", …" : ""}</span>` : "";
      return `<div class="hit"><div class="where"><a href="#/s/${esc(c.id)}">${esc(c.t)}</a><span class="chip">${esc(f.lang)}</span></div>
        <div class="where"><span class="path">${esc(f.path)}</span>${others}</div>
        <pre class="snip" data-snip="${h.t}"><span class="muted">…</span></pre>
        <div><button class="linkbtn" type="button" data-text="${h.t}" data-block="${f.block}" data-part="${f.part}">Show the whole file</button></div></div>`;
    }).join("") + "</div>" + (n > S.limit ? moreButton(n) : "");
    // the snippets, as the blocks arrive
    const rx = markRegex(S.q.trim());
    for (const h of hits) {
      const f = (byText[h.t] || [])[0];
      if (!f) continue;
      textOf(f.block, f.part).then((text) => {
        if (seq !== codeSeq) return;
        const el = $("results").querySelector(`[data-snip="${h.t}"]`);
        if (el) el.innerHTML = snippetOf(text, rx);
      }).catch(() => {});
    }
  }

  async function showCodeText(btn) {
    const box = btn.parentElement;
    if (box.querySelector(".codefile")) { box.querySelector(".codefile").remove(); btn.textContent = "Show the whole file"; return; }
    btn.textContent = "Loading …";
    const text = await textOf(Number(btn.dataset.block), Number(btn.dataset.part));
    const pre = document.createElement("pre");
    pre.className = "codefile";
    const rx = markRegex(S.q.trim());
    pre.innerHTML = text.split(/\r?\n/).map((l) => markIn(l, rx)).join("\n");
    box.appendChild(pre);
    btn.textContent = "Hide the file";
  }

  // ── references ──────────────────────────────────────────────────────────────
  // A title as Crossref gives it, with its markup shown as formatting
  // (italics, bold, sub- and superscripts, small capitals); any other text,
  // tags too, is shown as it is.
  const TAGS = { i: "i", b: "b", sub: "sub", sup: "sup", italic: "i", bold: "b", em: "em", strong: "strong", sc: "sc", scp: "sc" };
  // (Crossref writes some characters as HTML does: "&amp;", "&#8211;")
  const unent = (s) => String(s == null ? "" : s).replace(/&(amp|lt|gt|quot|apos|#\d{1,7}|#x[0-9a-f]{1,6});/gi, (m, e) => {
    const named = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" }[e.toLowerCase()];
    if (named) return named;
    const n = e[1] === "x" || e[1] === "X" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
    return n > 0 && n <= 0x10ffff ? String.fromCodePoint(n) : m;
  });
  const fmtText = (s) => esc(unent(s));
  const fmtTitle = (t) => fmtText(t).replace(/&lt;(\/?)(?:jats:)?(i|b|sub|sup|italic|bold|em|strong|scp?)&gt;/gi, (m, end, tag) => {
    const k = TAGS[tag.toLowerCase()];
    if (k === "sc") return end ? "</span>" : '<span class="sc">';
    return `<${end}${k}>`;
  });
  const plainTitle = (t) => unent(String(t || "").replace(/<[^>]{1,80}>/g, "")).replace(/\s+/g, " ").trim();
  const doiLink = (d) => d ? `<a class="doi" href="https://doi.org/${esc(d)}" rel="noopener">${esc(d)}</a>` : "";

  // the works the studies cite (data/refs.json.zst; build_index.py
  // write_references), column by column, the most cited first
  async function loadWorks() {
    if (works) return works;
    if (!worksLoading) worksLoading = getZst("data/refs.json.zst").then((w) => {
      w._s = w.t.map((t, i) => [plainTitle(t), w.a[i], w.j[i], w.y[i], w.d[i]].join(" ").toLowerCase());
      works = w;
      return w;
    });
    worksLoading.catch(() => { worksLoading = null; });
    return worksLoading;
  }

  async function renderRefs() {
    if (!works) {
      $("count").textContent = meta.works ? `Loading ${fmtInt(meta.works)} cited works …` : "Loading the cited works …";
      $("results").innerHTML = "";
      try { await loadWorks(); } catch (e) { $("results").innerHTML = `<div class="empty">The references could not be loaded (${esc(e.message)}).</div>`; return; }
      if (S.tab !== "refs") return;
    }
    const W = works, ts = terms(S.q);
    const out = [];
    let total = 0;
    for (let i = 0; i < W.t.length; i++) {
      if (ts.length && !hit(W._s[i], ts)) continue;
      const by = S.src ? W.c[i].filter((k) => crates[k].src === S.src) : W.c[i];
      if (!by.length) continue;
      total++;
      if (out.length < S.limit) out.push([i, by]);
    }
    $("count").textContent = `${fmtInt(total)} of ${fmtInt(W.t.length)} cited works`;
    if (!total) { $("results").innerHTML = '<div class="empty">No cited work matches.</div>'; return; }
    $("results").innerHTML = '<div class="list">' + out.map(([i, by]) => {
      const studies = by.map((k) => `<li><a href="#/s/${esc(crates[k].id)}">${esc(crates[k].t)}</a></li>`);
      return `<div class="hit work">
        <div class="ref-t">${W.t[i] ? fmtTitle(W.t[i]) : '<span class="muted">no title</span>'}</div>
        <div class="ref-m">${[W.a[i] && fmtText(W.a[i]), W.y[i] && esc(W.y[i]), W.j[i] && `<i>${fmtText(W.j[i])}</i>`, doiLink(W.d[i])].filter(Boolean).join(" · ")}</div>
        ${by.length <= 3 ? `<div class="ref-m">cited by <ul class="inline">${studies.join("")}</ul></div>`
          : `<details class="ref-by"><summary>cited by ${fmtInt(by.length)} studies</summary><ul>${studies.join("")}</ul></details>`}
      </div>`;
    }).join("") + "</div>" + moreButton(total);
  }

  // ── scales ──────────────────────────────────────────────────────────────────
  // every scale metacheck found in the studies' data files: a database
  // (data/scales/scales.sqlite3.000.png, ...; scripts/build_scales_db.py),
  // queried as the code is, with the code's search rules
  const scalesDb = sqlDb("data/scales/scales.json");

  const range = (lo, hi) => (lo != null && hi != null ? `${fmtNum(lo)} – ${fmtNum(hi)}` : "");
  const itemList = (it, n) => {
    const xs = String(it || "").split(" ").filter(Boolean);
    return `<span class="mono">${esc(xs.slice(0, n).join(", "))}${xs.length > n ? ", …" : ""}</span>`;
  };

  let scalesSeq = 0;
  async function renderScales() {
    const seq = ++scalesSeq;
    const q = ftsQuery(S.q.trim());
    const cond = [], args = [];
    // (an instrument's name is one from the paper or metacheck's list; a name
    // made of the words the column names begin with is not one, nor a topic:
    // what the paper says is measured)
    if (S.scKind === "named") cond.push("instrument IS NOT NULL");
    if (S.scKind === "topic") cond.push("name_source = 'topic'");
    if (S.scKind === "unnamed") cond.push("instrument IS NULL AND name_source IS NOT 'topic'");
    if (S.src) { cond.push("src = ?"); args.push(S.src); }
    if (q) { cond.push("scale_id IN (SELECT rowid FROM scale_text WHERE scale_text MATCH ?)"); args.push(q); }
    const where = cond.length ? " WHERE " + cond.join(" AND ") : "";
    $("count").textContent = "Searching the scales …";
    let cfg, tot, groups, rows;
    try {
      // an instrument is one group, with all its versions (group_key), and so
      // is a topic; a set without a name is a group of its own
      // (a scale counts once per data file: its occasions in one file are one)
      tot = (await scalesDb.query(`SELECT count(DISTINCT study || '|' || ifnull(data_file, '') || '|' || group_key) AS n, count(DISTINCT group_key) AS g,
        count(DISTINCT CASE WHEN instrument IS NOT NULL THEN group_key END) AS named,
        count(DISTINCT CASE WHEN name_source = 'topic' THEN group_key END) AS topics FROM scales${where}`, args))[0];
      groups = await scalesDb.query(`SELECT group_key AS k, max(instrument) AS gname, count(DISTINCT study) AS ns,
        max(CASE WHEN name_source = 'topic' THEN name END) AS tname
        FROM scales${where} GROUP BY group_key ORDER BY ns DESC, gname IS NULL, tname IS NULL, gname, tname LIMIT ${S.limit}`, args);
      rows = groups.length ? await scalesDb.query(`SELECT * FROM scales${where}${where ? " AND" : " WHERE"}
        group_key IN (${groups.map(() => "?").join(",")}) ORDER BY scale_id`, args.concat(groups.map((g) => g.k))) : [];
      // (the description of the database the counts came from)
      cfg = await scalesDb.config();
    } catch (e) {
      if (seq !== scalesSeq) return;
      $("count").textContent = "";
      $("results").innerHTML = `<div class="empty">${failed("The scales could not be searched", e)}</div>`;
      return;
    }
    if (seq !== scalesSeq || S.tab !== "scales") return;
    const unnamed = tot.g - tot.named - tot.topics;
    $("count").innerHTML = `${fmtInt(tot.n)} of ${fmtInt(cfg.scales)} scales; ${fmtInt(tot.named)} named instrument${tot.named === 1 ? "" : "s"}, ${tot.topics ? `${fmtInt(tot.topics)} named after a topic, ` : ""}${fmtInt(unnamed)} set${unnamed === 1 ? "" : "s"} without a name`;
    if (!tot.n) { $("results").innerHTML = '<div class="empty">No scale matches.</div>'; return; }
    const byGroup = {};
    rows.forEach((r) => (byGroup[r.group_key] = byGroup[r.group_key] || []).push(r));
    const row = (r) => {
      // (a study the page's list does not have: the database is of a newer build)
      const c = crates[r.study] || { t: r.study_id, id: r.study_id };
      // the name this study's scale has, when it is another version or a
      // subscale of the instrument the group shows
      const own = r.instrument && r.name && r.name !== r.instrument ? `<div class="muted" style="font-size:12px">${esc(r.name)}</div>` : "";
      return `<tr><td><a href="#/s/${esc(c.id)}">${esc(c.t)}</a>${own}</td>
        <td class="path">${r.occasion ? `<span class="muted">${esc(r.occasion)}</span> ` : ""}${esc(base(r.data_file || ""))}${r.osd_file ? ` <a href="${esc(r.osd_file)}" download title="its OpenScales file">.osd</a>` : ""}</td>
        <td class="n">${fmtInt(r.n_items)}</td><td>${itemList(r.items, 8)}</td><td class="n">${range(r.response_min, r.response_max)}</td>
        <td class="n">${r.alpha != null ? fmtNum(r.alpha) : ""}</td><td>${esc(r.scoring || "")}</td></tr>`;
    };
    const head = "<thead><tr><th>Study</th><th>File</th><th>Items</th><th>Item names</th><th>Answers</th><th>α</th><th>Scored as</th></tr></thead>";
    const cut = (t) => esc(t.length > 300 ? t.slice(0, 300) + " …" : t);
    $("results").innerHTML = '<div class="list">' + groups.map((g) => {
      const rs = byGroup[g.k] || [];
      const nf = new Set(rs.map((r) => r.study + "|" + (r.data_file || ""))).size;
      const first = rs[0] || {};
      // (a set named only from the words its column names begin with has no
      // instrument's name; those words are shown beside its items)
      const words = !g.gname && !g.tname && first.name ? ` <span class="muted" style="font-size:12px">(column words: ${esc(first.name)})</span>` : "";
      const title = g.gname ? esc(g.gname) : g.tname ? `<span class="muted">Topic:</span> ${esc(g.tname)}`
        : `<span class="muted">No name:</span> ${itemList(first.items, 6)}${words}`;
      const labels = !g.gname && !g.tname && first.labels ? `<div class="ref-m">${cut(first.labels)}</div>` : "";
      // (the answers as the first data file with labelled answers gives them)
      const withAnswers = rs.find((r) => r.answers);
      const answers = withAnswers ? `<div class="ref-m">Answers: ${cut(withAnswers.answers)}</div>` : "";
      const table = `<div class="table-wrap"><table>${head}<tbody>${rs.map(row).join("")}</tbody></table></div>`;
      return `<div class="hit work"><div class="ref-t">${title}</div>
        <div class="ref-m">${fmtInt(g.ns)} stud${g.ns === 1 ? "y" : "ies"}${nf > g.ns ? `, ${fmtInt(nf)} data files` : ""}</div>${labels}${answers}
        ${rs.length <= 3 ? table : `<details class="ref-by"><summary>show the ${fmtInt(nf)} data file${nf === 1 ? "" : "s"}</summary>${table}</details>`}</div>`;
    }).join("") + "</div>" + moreButton(tot.g);
  }

  // ── tasks ───────────────────────────────────────────────────────────────────
  // every experimental task metacheck found in the studies' trial-level data
  // files: a database (data/tasks/tasks.sqlite3.000.png, ...;
  // scripts/build_tasks_db.py), queried as the scales are
  const tasksDb = sqlDb("data/tasks/tasks.json");

  // a task's response time, accuracy and condition columns, as a list
  const taskColumns = (r) => [r.rt_variable, r.accuracy_variable, r.condition_variable].filter(Boolean);
  const meanSd = (m, s, unit) => (m != null ? `${fmtNum(m)}${unit ? " " + esc(unit) : ""}${s != null ? ` <span class="muted">(${fmtNum(s)})</span>` : ""}` : "");
  const trialsOf = (med, lo, hi) => (med != null ? `${fmtNum(med)}${lo != null && hi != null && lo !== hi ? ` <span class="muted">(${fmtNum(lo)} – ${fmtNum(hi)})</span>` : ""}` : "");

  let tasksSeq = 0;
  async function renderTasks() {
    const seq = ++tasksSeq;
    const q = ftsQuery(S.q.trim());
    const cond = [], args = [];
    // (a named task has a name of metacheck's list of tasks; the name a task
    // has from the study's own files, columns or program is not one)
    if (S.tkKind === "named") cond.push("standard_name IS NOT NULL");
    if (S.tkKind === "unnamed") cond.push("standard_name IS NULL");
    if (S.src) { cond.push("src = ?"); args.push(S.src); }
    if (q) { cond.push("task_id IN (SELECT rowid FROM task_text WHERE task_text MATCH ?)"); args.push(q); }
    const where = cond.length ? " WHERE " + cond.join(" AND ") : "";
    $("count").textContent = "Searching the tasks …";
    let cfg, tot, groups, rows;
    try {
      // a named task is one group, with every study that has it; a task
      // without a name is a group of its own (with the tasks of its study
      // that the study gives the same name)
      tot = (await tasksDb.query(`SELECT count(*) AS n, count(DISTINCT group_key) AS g,
        count(DISTINCT CASE WHEN standard_name IS NOT NULL THEN group_key END) AS named,
        count(DISTINCT CASE WHEN standard_name IS NULL AND name_in_paper IS NOT NULL THEN group_key END) AS paper FROM tasks${where}`, args))[0];
      groups = await tasksDb.query(`SELECT group_key AS k, max(standard_name) AS gname, max(standard_url) AS gurl,
        count(DISTINCT study) AS ns, count(*) AS nt
        FROM tasks${where} GROUP BY group_key ORDER BY gname IS NULL, ns DESC, nt DESC, gname LIMIT ${S.limit}`, args);
      rows = groups.length ? await tasksDb.query(`SELECT * FROM tasks${where}${where ? " AND" : " WHERE"}
        group_key IN (${groups.map(() => "?").join(",")}) ORDER BY task_id`, args.concat(groups.map((g) => g.k))) : [];
      cfg = await tasksDb.config();
    } catch (e) {
      if (seq !== tasksSeq) return;
      $("count").textContent = "";
      $("results").innerHTML = `<div class="empty">${failed("The tasks could not be searched", e)}</div>`;
      return;
    }
    if (seq !== tasksSeq || S.tab !== "tasks") return;
    const unnamed = tot.g - tot.named - tot.paper;
    $("count").innerHTML = `${fmtInt(tot.n)} of ${fmtInt(cfg.tasks)} tasks in ${fmtInt(tot.g)} group${tot.g === 1 ? "" : "s"}: ${fmtInt(tot.named)} named in the list of tasks, ${fmtInt(tot.paper)} named in the paper only, ${fmtInt(unnamed)} without a name`;
    if (!tot.n) { $("results").innerHTML = '<div class="empty">No task matches.</div>'; return; }
    const byGroup = {};
    rows.forEach((r) => (byGroup[r.group_key] = byGroup[r.group_key] || []).push(r));
    const row = (r) => {
      // (a study the page's list does not have: the database is of a newer build)
      const c = crates[r.study] || { t: r.study_id, id: r.study_id };
      // the name the study itself gives the task, under a named task
      // (and that the name is the one task the paper names, not one the files give)
      const own = (r.standard_name && r.name && r.name.toLowerCase() !== r.standard_name.toLowerCase() ? `<div class="muted" style="font-size:12px">${esc(r.name)}</div>` : "")
        + (r.standard_name && r.name_confidence === "low" ? '<div class="muted" style="font-size:12px">the task its paper names most; the files do not name it</div>' : "")
        // the phases of the task that a column of its files names
        + (r.phases ? `<div class="muted" style="font-size:12px">phases: ${esc(r.phases)}</div>` : "");
      // (other files with the same trials in another version are not tasks of their own)
      const versions = r.n_version_files > 0 ? `<div class="muted" style="font-size:12px">the same trials in ${fmtInt(r.n_version_files)} other file${r.n_version_files === 1 ? "" : "s"}</div>` : "";
      return `<tr><td><a href="#/s/${esc(c.id)}">${esc(c.t)}</a>${own}</td>
        <td class="path">${esc(base(r.data_file || ""))}${r.n_files > 1 ? ` <span class="muted">and ${fmtInt(r.n_files - 1)} more</span>` : ""}${versions}</td>
        <td>${esc(r.software || "")}</td><td class="n">${r.n_participants != null ? fmtInt(r.n_participants) : ""}</td>
        <td class="n">${trialsOf(r.trials_median, r.trials_min, r.trials_max)}</td>
        <td>${r.condition_variable ? `<span class="mono">${esc(r.condition_variable)}</span>: ` : ""}${esc(r.conditions || "")}</td>
        <td class="n">${meanSd(r.rt_mean, r.rt_sd, r.rt_unit)}</td><td class="n">${meanSd(r.accuracy_mean, r.accuracy_sd)}</td></tr>`;
    };
    const head = "<thead><tr><th>Study</th><th>File</th><th>Software</th><th>Participants</th><th>Trials each</th><th>Conditions</th><th>Response time, mean (SD)</th><th>Accuracy, mean (SD)</th></tr></thead>";
    $("results").innerHTML = '<div class="list">' + groups.map((g) => {
      const rs = byGroup[g.k] || [];
      const first = rs[0] || {};
      const cols = [...new Set(rs.flatMap(taskColumns))];
      // (a task without a name of the list is shown by its columns; the name
      // the study gives it, mostly from its files, is shown beside them)
      const called = !g.gname && first.name ? ` <span class="muted" style="font-size:12px">(called ${esc(first.name)} in the study${first.name_source ? `, from ${esc(first.name_source)}` : ""})</span>` : "";
      const title = g.gname ? esc(g.gname) + (g.gurl ? ` <a href="${esc(g.gurl)}" target="_blank" rel="noopener" style="font-size:12px">in the list of tasks</a>` : "")
        // (the paper's own name for the task, which the list of tasks does not have)
        : first.name_in_paper ? `<span class="muted">Named in the paper:</span> ${esc(first.name_in_paper)}${called}`
        : `<span class="muted">No name:</span> <span class="mono">${esc(cols.slice(0, 6).join(", "))}</span>${called}`;
      const table = `<div class="table-wrap"><table>${head}<tbody>${rs.map(row).join("")}</tbody></table></div>`;
      return `<div class="hit work"><div class="ref-t">${title}</div>
        <div class="ref-m">${fmtInt(g.ns)} stud${g.ns === 1 ? "y" : "ies"}${g.nt > g.ns ? `, ${fmtInt(g.nt)} tasks` : ""}</div>
        ${rs.length <= 3 ? table : `<details class="ref-by"><summary>show the ${fmtInt(rs.length)} tasks</summary>${table}</details>`}</div>`;
    }).join("") + "</div>" + moreButton(tot.g);
  }

  // ── (pre)registrations ──────────────────────────────────────────────────────
  // the records of the study registries (ClinicalTrials.gov, the registries of
  // the WHO's network, the OSF, AsPredicted): a database kept with the
  // registry snapshots on the EOSC container (scienceverse/snapshots,
  // registries/search_db.R), queried as the code is, with the code's search
  // rules. Its table r holds the records, x their long texts, f the values the
  // filters use, s the preregistrations' answers in the fields of metacheck's
  // preregistration schema, t the word index (with the filters' values as
  // words); a record's rowid is its place in the order of registration, so the
  // newest come first without sorting. The registries are in two groups:
  // 1 the preregistrations (the OSF and AsPredicted, whose records answer the
  // schema's questions) and 2 the other registrations. One search counts both
  // groups and lists the records of one.
  const REGS = "https://s3.eu-1.iaas.open-science-cloud.ec.europa.eu/metacheck/search/registrations.json";
  let regInfo = {};
  // (a database of before the groups has none: all its registries count as
  // registrations)
  let regGroups = false;
  const grpRecords = { 1: 0, 2: 0 };
  const GRP_NAME = { 1: "Preregistrations", 2: "Registrations" };
  const regsDb = sqlDb(REGS, async (worker) => {
    let rs;
    try {
      rs = await worker.db.query("SELECT reg, registry, name, records, grp FROM registries ORDER BY records DESC");
      regGroups = true;
    } catch (e) {
      rs = await worker.db.query("SELECT reg, registry, name, records, 2 AS grp FROM registries ORDER BY records DESC");
      regGroups = false;
    }
    regInfo = {};
    grpRecords[1] = 0;
    grpRecords[2] = 0;
    rs.forEach((r) => { regInfo[r.reg] = r; regInfo[r.registry] = r; grpRecords[r.grp] += r.records; });
    const opt = (r) => `<option value="${r.reg}">${esc(r.name)} (${fmtInt(r.records)})</option>`;
    $("rg-reg").innerHTML = '<option value="">Every registry</option>' + (regGroups
      ? [1, 2].map((g) => `<optgroup label="${GRP_NAME[g]}">${rs.filter((r) => r.grp === g).map(opt).join("")}</optgroup>`).join("")
      : rs.map(opt).join(""));
    $("rg-reg").value = S.rgReg || "";
  });
  const REG_COLS = "rowid, id, registry, url, title, date_registered, date_start, registered_prospectively, days_registered_after_start, " +
    "sample_size, sample_size_text, study_type, status, sponsor, conditions, countries";
  // the columns of the word index that hold the preregistrations' answers
  const PREREG_IN = ["questions", "design", "variables", "sample", "analyses", "exclusions", "other"];
  // the preregistrations' answers by group of questions, with the names of
  // the fields of metacheck's preregistration schema (search_db.R's
  // schema_groups; sample_size_text is in r)
  const SCHEMA_GROUPS = [
    ["Research questions and hypotheses", [["research_questions", "Research questions"], ["hypotheses_main", "Main hypotheses"],
      ["hypotheses_interactions", "Hypotheses about interactions"], ["theoretical_rationale", "Theoretical rationale"]]],
    ["Design", [["study_design_overview", "Design"], ["design_independent_variables", "Independent variables"],
      ["manipulated_variables", "Manipulated variables"], ["design_covariates_moderators", "Covariates and moderators"],
      ["blinding", "Blinding"], ["randomization", "Randomisation"]]],
    ["Variables", [["design_dependent_variables", "Dependent variables"], ["measured_variables", "Measured variables"],
      ["indices", "Indices"], ["manipulation_checks", "Manipulation checks"]]],
    ["Sample and data collection", [["sample_size_text", "Sample size"], ["sample_size_rationale", "Sample size rationale"],
      ["stopping_rule", "Stopping rule"], ["data_collection_procedures", "Data collection"], ["existing_data", "Existing data"],
      ["existing_data_explanation", "Existing data, explained"]]],
    ["Analyses", [["statistical_tests", "Statistical tests"], ["additional_analyses", "Additional analyses"],
      ["transformations", "Transformations"], ["inference_criteria", "Inference criteria"],
      ["multiple_testing_correction", "Correction for multiple tests"], ["assumptions_and_contingencies", "Assumptions and contingencies"],
      ["exploratory_analyses", "Exploratory analyses"]]],
    ["Exclusions, outliers and missing data", [["data_exclusion_criteria", "Exclusion criteria"],
      ["outliers_and_exclusions", "Outliers and exclusions"], ["missing_data_handling", "Missing data"]]],
    ["Description and other comments", [["description", "Description"], ["additional_comments", "Other comments"]]],
  ];

  let regsSeq = 0;
  async function renderRegs() {
    const seq = ++regsSeq;
    const desc = S.rgSort !== "old";
    $("count").textContent = "Searching the (pre)registrations …";
    let cfg, rows;
    // (the group is known once the database has been opened)
    let G = 2;
    const totals = { 1: 0, 2: 0 };
    let ids = [];
    const templates = {};
    try {
      cfg = await regsDb.config();
      G = regGroups ? Number(S.rgGrp || 1) : 2;
      // the words, in one field when one is chosen (FTS5's column filter), and
      // the filters as the words the index holds for them in its column tags
      // (registries/search_db.R): reg<registry>, k<kind>, p<1 or 0>, y<year>,
      // g<group>
      const words = ftsQuery(S.q.trim());
      const tags = [];
      if (S.rgReg) tags.push(`"reg${Number(S.rgReg)}"`);
      if (S.rgKind) tags.push(`"k${Number(S.rgKind)}"`);
      if (S.rgProsp !== "") tags.push(`"p${Number(S.rgProsp)}"`);
      let none = false;
      if (S.rgY0 != null || S.rgY1 != null) {
        const lo = Math.max(Math.ceil(S.rgY0 != null ? S.rgY0 : cfg.year_min), cfg.year_min);
        const hi = Math.min(Math.floor(S.rgY1 != null ? S.rgY1 : cfg.year_max), cfg.year_max);
        if (lo > hi) none = true;
        else tags.push("(" + Array.from({ length: hi - lo + 1 }, (_, k) => `"y${lo + k}"`).join(" OR ") + ")");
      }
      // the sample size, from f
      const fc = [], fa = [];
      if (S.rgN0 != null) { fc.push("f.n >= ?"); fa.push(S.rgN0); }
      if (S.rgN1 != null) { fc.push("f.n <= ?"); fa.push(S.rgN1); }
      const order = desc ? " DESC" : "";
      const by = (col) => (S.rgSort === "rank" ? "rank" : col + order);
      const chosen = S.rgReg ? regInfo[Number(S.rgReg)] : null;
      // the number of records of group g that match, and (list) their first ids
      const search = async (g, list) => {
        // (nothing of the other group: a registry of one group, or a field
        // that only preregistrations have)
        if (none || (regGroups && chosen && chosen.grp !== g) || (g === 2 && PREREG_IN.includes(S.rgIn))) return { total: 0, ids: [] };
        const gt = regGroups ? tags.concat(`"g${g}"`) : tags;
        const q = [words && (S.rgIn ? `${S.rgIn} : (${words})` : `(${words})`), gt.length && `tags : (${gt.join(" AND ")})`].filter(Boolean).join(" AND ");
        if (!words && !tags.length) {
          // only the group, and the sample size: from f
          const where = (regGroups ? ["f.grp = ?"] : []).concat(fc);
          const args = (regGroups ? [g] : []).concat(fa);
          const w = where.length ? " WHERE " + where.join(" AND ") : "";
          const total = fc.length ? (await regsDb.query(`SELECT count(*) AS n FROM f${w}`, args))[0].n : (regGroups ? grpRecords[g] : cfg.records);
          const found = list ? (await regsDb.query(`SELECT f.rowid AS i FROM f${w} ORDER BY f.rowid${order} LIMIT ${S.limit}`, args)).map((r) => r.i) : [];
          return { total, ids: found };
        }
        if (!fc.length) {
          // (the word index gives the newest, the oldest or the best match
          // itself; one registry alone: its number of records is known)
          const total = !words && tags.length === 1 && chosen ? chosen.records
            : (await regsDb.query("SELECT count(*) AS n FROM t WHERE t MATCH ?", [q]))[0].n;
          const found = list ? (await regsDb.query(`SELECT rowid AS i FROM t WHERE t MATCH ? ORDER BY ${by("rowid")} LIMIT ${S.limit}`, [q])).map((r) => r.i) : [];
          return { total, ids: found };
        }
        const join = ` FROM t JOIN f ON f.rowid = t.rowid WHERE t MATCH ? AND ${fc.join(" AND ")}`;
        const total = (await regsDb.query(`SELECT count(*) AS n${join}`, [q].concat(fa)))[0].n;
        const found = list ? (await regsDb.query(`SELECT t.rowid AS i${join} ORDER BY ${by("t.rowid")} LIMIT ${S.limit}`, [q].concat(fa))).map((r) => r.i) : [];
        return { total, ids: found };
      };
      for (const g of regGroups ? [G, 3 - G] : [2]) {
        const res = await search(g, g === G);
        totals[g] = res.total;
        if (g === G) ids = res.ids;
      }
      const marks = ids.map(() => "?").join(",");
      rows = ids.length ? await regsDb.query(`SELECT ${REG_COLS} FROM r WHERE rowid IN (${marks})`, ids) : [];
      if (G === 1 && ids.length) {
        (await regsDb.query(`SELECT rowid, template_name FROM s WHERE rowid IN (${marks})`, ids)).forEach((r) => { templates[r.rowid] = r.template_name; });
      }
    } catch (e) {
      if (seq !== regsSeq) return;
      $("count").textContent = "";
      $("results").innerHTML = `<div class="empty">${failed("The (pre)registrations could not be searched", e)}</div>`;
      return;
    }
    if (seq !== regsSeq || S.tab !== "regs") return;
    const total = totals[G];
    $("count").innerHTML = `${fmtInt(totals[1] + totals[2])} of ${fmtInt(cfg.records)} (pre)registrations · from the <a href="https://github.com/scienceverse/snapshots" target="_blank" rel="noopener">registry snapshots</a> of ${esc(String(cfg.built || "").slice(0, 10))}`;
    // the two groups, each with its number of matches; the chosen one is listed
    const groups = regGroups ? `<div class="rg-groups" role="group" aria-label="Show">${[1, 2].map((g) =>
      `<button class="btn" type="button" data-grp="${g}" aria-pressed="${g === G}">${GRP_NAME[g]} (${fmtInt(totals[g])})</button>`).join("")}</div>` : "";
    if (!total || !rows.length) {
      $("results").innerHTML = groups + `<div class="empty">No ${G === 1 ? "preregistration" : "registration"} matches.</div>`;
      return;
    }
    const byId = {};
    rows.forEach((r) => { byId[r.rowid] = r; });
    const cut = (t, n) => esc(t.length > n ? t.slice(0, n) + " …" : t);
    $("results").innerHTML = groups + '<div class="list">' + ids.map((i) => byId[i]).filter(Boolean).map((r) => {
      const reg = regInfo[r.registry];
      const pre = G === 1;
      // (for a preregistration: AsPredicted's answer that no data were collected)
      const when = pre ? (r.registered_prospectively === 1 ? "no data collected before registering" : "")
        : r.registered_prospectively === 1 ? "registered before the start"
        : r.registered_prospectively === 0 ? (r.days_registered_after_start != null ? `registered ${fmtInt(r.days_registered_after_start)} days after the start` : "registered after the start") : "";
      const n = r.sample_size != null ? `N = ${fmtInt(r.sample_size)}` : r.sample_size_text ? `N: ${cut(r.sample_size_text, 80)}` : "";
      const meta = [`<span class="mono">${esc(r.id)}</span>`, esc(reg ? reg.name : r.registry), pre && templates[r.rowid] && (!reg || templates[r.rowid] !== reg.name) && cut(templates[r.rowid], 80),
        r.date_registered && `registered ${esc(r.date_registered)}`, r.date_start && `start ${esc(r.date_start)}`, when,
        !pre && r.study_type && cut(r.study_type, 60), r.status && esc(r.status), n].filter(Boolean).join(" · ");
      const title = r.title ? fmtText(r.title) : '<span class="muted">no title</span>';
      return `<div class="hit"><div class="ref-t">${r.url ? `<a href="${esc(r.url)}" target="_blank" rel="noopener">${title}</a>` : title}</div>
        <div class="ref-m">${meta}</div>
        ${r.conditions ? `<div class="ref-m">Conditions: ${cut(r.conditions, 300)}</div>` : ""}
        ${r.sponsor ? `<div class="ref-m">Sponsor: ${cut(r.sponsor, 200)}</div>` : ""}
        ${r.countries ? `<div class="ref-m">Countries: ${cut(r.countries, 200)}</div>` : ""}
        <details class="ref-by" data-reg="${r.rowid}" data-grp="${G}"><summary>${pre ? "the answers to the preregistration's questions" : "interventions and outcomes"}</summary><div class="rg-more muted">Loading …</div></details></div>`;
    }).join("") + "</div>" + moreButton(total);
  }

  // a block of s: JSON compressed with zlib (search_db.R), unpacked by the browser
  async function unpackJSON(bytes) {
    const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("deflate"));
    return JSON.parse(await new Response(stream).text());
  }

  // the long texts of a registration, or the answers of a preregistration,
  // read when its details are opened
  async function showRegDetails(d) {
    d.dataset.loaded = "1";
    const box = d.querySelector(".rg-more");
    const kv = (k, v) => (v ? `<dt>${esc(k)}</dt><dd style="white-space:pre-line">${esc(v)}</dd>` : "");
    try {
      let html;
      if (d.dataset.grp === "1") {
        const r = (await regsDb.query("SELECT s.template_name AS t, s.z AS z, r.sample_size_text AS n FROM s JOIN r ON r.rowid = s.rowid WHERE s.rowid = ?",
          [Number(d.dataset.reg)]))[0] || {};
        const a = r.z ? await unpackJSON(r.z) : {};
        if (r.n) a.sample_size_text = r.n;
        const tpl = r.t ? `<div class="ref-m">Template: ${esc(r.t)}${a.template_version ? `, version ${esc(a.template_version)}` : ""}</div>` : "";
        html = SCHEMA_GROUPS.map(([head, fields]) => {
          const rows = fields.map(([f, label]) => kv(label, a[f])).join("");
          return rows ? `<h4>${esc(head)}</h4><dl class="kv">${rows}</dl>` : "";
        }).join("");
        html = html ? tpl + html : "";
      } else {
        const r = (await regsDb.query("SELECT interventions, primary_outcomes, secondary_outcomes FROM x WHERE rowid = ?", [Number(d.dataset.reg)]))[0] || {};
        html = kv("Interventions", r.interventions) + kv("Primary outcomes", r.primary_outcomes) + kv("Secondary outcomes", r.secondary_outcomes);
        if (html) html = `<dl class="kv">${html}</dl>`;
      }
      box.classList.remove("muted");
      box.innerHTML = html || `<span class="muted">The ${d.dataset.grp === "1" ? "preregistration answers none of these questions" : "registry gives none"}.</span>`;
    } catch (e) {
      delete d.dataset.loaded;
      box.innerHTML = failed("The registration could not be read", e);
    }
  }

  function moreButton(total) {
    return total > S.limit ? `<div class="more"><button class="btn" type="button" data-more>Show ${fmtInt(Math.min(PAGE[S.tab], total - S.limit))} more of ${fmtInt(total)}</button></div>` : "";
  }

  // ── a study's page ──────────────────────────────────────────────────────────
  const unknown = (v) => (v === "unknown" ? '<span class="unknown">unknown</span>' : esc(v));

  // Why a variable has its level of measurement, in a sentence: the crate
  // gives the evidence in a few words (metacheck:levelEvidence), or "none"
  // when no level can be told. Evidence this list does not know is shown as
  // the crate has it.
  const WHY = {
    "stored as a date": "The values are dates or times.",
    "concept": "The name or label shows what was measured (such as age, a reaction time or gender), and that has a known level.",
    "equals the mean or sum of items": "Each value equals the mean or the sum of a set of item columns in the same table, so it is a score.",
    "pairs one to one with a text column": "Each number goes with exactly one text in another column of the table, so the numbers are codes for categories.",
    "neighbouring columns with the same range": "It is one of a row of neighbouring columns of whole numbers that all have the same lowest and highest value, as the items of a rating scale have.",
    "numbered items with the same range": "It is one of a set of columns with numbered names (such as item_1, item_2) that hold the same range of whole numbers, as the items of a rating scale have.",
    "ranges of numbers": "The values are ranges of numbers (such as 18-29, 30-39), which have an order.",
    "ordered answer words": "The values are answer words that have an order (such as from “strongly disagree” to “strongly agree”).",
    "numbers with decimals or many values": "The values are numbers with decimals, or whole numbers with many different values.",
    "identifier": "The column identifies a participant, a row or another unit: its values are names, not amounts.",
    "two values": "The column has only two different values.",
    "text": "The values are text without an order that could be recognised.",
    "value labels": "A codebook gives a label to each value.",
  };
  const WHY_NOT = {
    unknown: "The values are a small number of whole numbers. Nothing in the data shows whether they are categories, ranks or amounts.",
    empty: "The column has no values.",
    constant: "Every row has the same value.",
  };
  function whyLevel(v) {
    if (v.level === "unknown" && v.shape === "too few values") return "The column has fewer than 30 values, too few to tell the level from.";
    if (v.level === "unknown" && v.shape !== "few whole numbers") return "Nothing in the data shows the level of measurement.";
    if (WHY_NOT[v.level]) return WHY_NOT[v.level];
    if (!v.evidence || v.evidence === "none") return "";
    return WHY[v.evidence] || v.evidence;
  }

  function varDetail(v, files, cols) {
    const kv = (k, val) => (val == null || val === "" ? "" : `<dt>${k}</dt><dd>${val}</dd>`);
    const f = v.file != null ? files[v.file] : null;
    const about = [kv("Label", esc(v.label)), kv("Question", esc(v.question)), kv("Concept", esc(v.concept)),
      kv("Unit", esc(v.unit)), kv("Level", esc(v.level)),
      kv("Why this level", esc(whyLevel(v))),
      kv("The values are", esc(v.shape)), kv("Stored as", esc(v.rep)), kv("Role", esc(v.role)),
      kv("Its labels are in column", esc(v.labels_from)), kv("It is the mean or sum of", esc([].concat(v.score_of || []).join(", "))),
      kv("Sheet", esc(v.sheet)), kv("File", f ? `<span class="mono">${esc(f.p)}</span>` : ""),
      kv("Label from", esc(v.label_from)), kv("Quality", esc(v.quality)),
      kv("Scale", v.sc != null && v.scaleName ? esc(v.scaleName) : v.fr ? "a rating column in no scale" : "")].join("");
    const s = Object.assign({}, v.stats || {});
    if (v.min != null) s.min = v.min;
    if (v.max != null) s.max = v.max;
    const order = ["n", "n_missing", "n_unique", "mode", "mode_n", "mean", "sd", "se", "median", "min", "max", "p25", "p75", "iqr", "skewness", "kurtosis"];
    const named = { n_missing: "missing", n_unique: "distinct values", mode: "most frequent", mode_n: "its count" };
    const keys = Object.keys(s).sort((a, b) => ((order.indexOf(a) + 1) || 99) - ((order.indexOf(b) + 1) || 99));
    // the most frequent value can be text: it goes before its count
    if (v.mode != null) keys.splice(keys.includes("mode_n") ? keys.indexOf("mode_n") : keys.length, 0, "mode");
    const stats = keys.length ? `<div><h4>Statistics</h4><div class="stats">${keys.map((k) => `<div><b>${esc(named[k] || k)}</b><span>${k === "mode" ? esc(v.mode) : fmtNum(s[k])}</span></div>`).join("")}</div></div>` : "";
    // how often each value occurs (variables with at most 20 distinct values)
    const freq = v.freq ? `<div><h4>How often each value occurs</h4><div class="codes">${v.freq.map(([a, n]) => `<span class="v">${fmtInt(n)}</span><span>${esc(a)}</span>`).join("")}</div></div>` : "";
    const codes = v.codes ? `<div><h4>Codes</h4><div class="codes">${v.codes.map(([a, b]) => `<span class="v">${esc(a)}</span><span>${esc(b)}</span>`).join("")}</div></div>` : "";
    let miss = "";
    if (v.missing != null) {
      let m = v.missing;
      try { if (typeof m === "string") m = JSON.parse(m); } catch (e) { /* text */ }
      miss = `<div><h4>Missing-value codes</h4>${m && typeof m === "object" && !Array.isArray(m)
        ? `<div class="codes">${Object.entries(m).map(([a, b]) => `<span class="v">${esc(a)}</span><span>${esc(b)}</span>`).join("")}</div>`
        : `<div class="ex">${esc([].concat(m).join(", "))}</div>`}</div>`;
    }
    // (the counted values already show every value)
    const ex = v.examples && !v.freq ? `<div><h4>Example values</h4><div class="ex">${esc(String(v.examples).split(/\s*\|\s*/).join("  ·  "))}</div></div>` : "";
    return `<tr class="vd"><td colspan="${cols}"><div class="vgrid"><div><h4>About</h4><dl class="kv">${about || '<dd class="muted">No description</dd>'}</dl></div>${stats}${freq}${codes}${miss}${ex}</div></td></tr>`;
  }

  // What a row of a data table is: one unit (a participant) per row, several
  // rows per unit, or not told; with the variable that identifies the unit and
  // how that was told. A table without column names has no variables listed.
  // where a file can be got: a link to the file itself, else to the archive
  // it was unpacked from, else to its repository (`fallback`: the study's)
  function getFile(f, fallback) {
    const web = (u) => typeof u === "string" && /^https?:\/\//.test(u);
    if (web(f.u)) return `<a href="${esc(f.u)}" rel="noopener">Download</a>`;
    if (web(f.au)) return `<a href="${esc(f.au)}" rel="noopener">Download the archive it is in</a>`;
    const r = web(f.ru) ? f.ru : web(fallback) ? fallback : null;
    return r ? `<a href="${esc(r)}" rel="noopener">Open the repository</a>` : "";
  }

  function rowOf(f) {
    if (!f.tk) return "";
    if (f.tk === "no column names") return `<span class="chip warn">no column names</span> <span class="muted">the file has no row of column names, so its ${f.cc != null ? fmtInt(f.cc) + " " : ""}columns are not listed as variables</span>`;
    if (f.tk === "unknown") return '<span class="muted">could not be determined</span>';
    if (f.tk === "few rows") return '<span class="muted">too few rows to tell (fewer than 30)</span>';
    const unit = f.tu ? `<span class="mono">${esc(f.tu)}</span>` : "";
    if (f.tk === "one row per unit") return `one participant or other unit${unit ? `, identified by ${unit}` : ""}`;
    // (two or three identifiers that tell the rows apart together, such as
    // a participant and an item: "participant + item")
    if (f.tk === "one row per combination of units") return `one combination of ${unit || "several units"} <span class="muted">(such as one participant's answer to one item)</span>`;
    if (f.tk === "several rows per unit" && String(f.tu || "").includes(" + ")) return `one of several rows of a combination of ${unit} <span class="muted">(${fmtNum(f.tr)} rows each on average)</span>`;
    if (f.tk === "several rows per unit") return `one of several rows of a participant or other unit${unit ? `, identified by ${unit}` : ""}${f.tr != null ? ` <span class="muted">(${fmtNum(f.tr)} rows each on average)</span>` : ""}`;
    return esc(f.tk);
  }

  function summaryOf(v) {
    const s = v.stats || {};
    if (s.mean != null) return `M ${fmtNum(s.mean)}${s.sd != null ? ` · SD ${fmtNum(s.sd)}` : ""}`;
    if (v.quality === "empty" || v.level === "empty") return '<span class="chip warn">empty</span>';
    if (v.codes) return `${v.codes.length} code${v.codes.length > 1 ? "s" : ""}`;
    if (v.mode != null) return modeSummary(v.mode, s.mode_n);
    if (v.min != null || v.max != null) return `${fmtNum(v.min)} – ${fmtNum(v.max)}`;
    return '<span class="muted">–</span>';
  }

  async function showCrate(id, focusVar) {
    $("search-view").hidden = true;
    const view = $("crate-view");
    view.hidden = false;
    view.innerHTML = '<div class="empty">Loading …</div>';
    let d;
    try { d = await getZst(`data/crate/${encodeURIComponent(id)}.json.zst`); } catch (e) {
      view.innerHTML = `<p><a class="back" href="#">← Back to the search</a></p><div class="empty">This study is not in the index.</div>`;
      return;
    }
    const files = d.files || [], vs = d.variables || [];
    // a study with many variables has them in parts of 2,000 (build_index.py
    // VPAGE): the first comes with the study, the others when they are needed
    const total = d.nvars != null ? d.nvars : vs.length, nParts = d.vparts || 1;
    let loadedParts = 1;
    const loadPart = async () => {
      if (loadedParts >= nParts) return false;
      const part = await getZst(`data/crate/${encodeURIComponent(id)}.${loadedParts}.json.zst`);
      vs.push(...part);
      loadedParts++;
      return true;
    };
    const notStored = files.filter((f) => f.st === false).length;
    // files the repository lists that were not downloaded (build_index.py "dl")
    const notDownloaded = files.filter((f) => f.dl === false).length;
    const link = sourceLink(d.src, d.key);
    const authors = (d.authors || []).map((a) => a.orcid ? `<a href="${esc(a.orcid)}">${esc(a.name)}</a>` : esc(a.name)).join(", ");
    const fact = (k, v) => `<div class="fact"><b>${k}</b><span>${v}</span></div>`;
    const anySheet = vs.some((v) => v.sheet);
    // what a row of a data table is, where the crate tells (metacheck 0.5.2)
    const anyKind = files.some((f) => f.tk);
    // the scales found in the data (metacheck 0.5.2.32): each variable's scale
    const scs = d.scales || [];
    const anyScale = scs.length > 0 || vs.some((v) => v.fr);
    const cols = 7 + (anySheet ? 1 : 0) + (anyScale ? 1 : 0);
    const st = { q: "", level: "", inScale: "", limit: 200, open: new Set(focusVar ? [focusVar] : []) };
    view.innerHTML = `<article class="crate">
      <p><a class="back" href="#">← Back to the search</a></p>
      <div><div class="meta"><span class="chip src">${esc(d.src_label)} ${esc(d.key)}</span>${d.date ? `<span>described ${esc(d.date)}${d.metacheck ? ` by metacheck ${esc(d.metacheck)}` : ""}</span>` : ""}</div>
        <h1>${esc(d.title)}</h1>
        ${authors ? `<div class="muted">${authors}</div>` : ""}</div>
      <div class="facts">
        ${fact("Files", fmtInt(files.length) + (notDownloaded ? ` <span class="muted">· ${fmtInt(notDownloaded)} not downloaded</span>` : "") + (notStored ? ` <span class="muted">· ${fmtInt(notStored)} not stored</span>` : ""))}
        ${fact("Data tables", fmtInt(files.filter((f) => f.v).length))}
        ${fact("Variables", fmtInt(total))}
        ${fact("Licence", d.licence ? unknown(d.licence) : "–")}
        ${d.doi ? fact("Paper", `<a href="${esc(d.doi)}">${esc(d.doi.replace(/^https:\/\/doi.org\//, ""))}</a>`) : ""}
        ${link ? fact("Source", `<a href="${esc(link.href)}">${esc(link.label)}</a>`) : ""}
      </div>
      ${(d.keywords || []).length ? `<div class="meta">${d.keywords.map((k) => `<span class="chip">${esc(k)}</span>`).join("")}</div>` : ""}
      <section><h2>Variables</h2>${vs.length ? `<div class="tools">
          <input class="field" id="cv-q" type="search" placeholder="Search this study's variables" aria-label="Search this study's variables">
          <select class="field" id="cv-level" aria-label="Level"><option value="">Every level</option>${[...new Set(vs.map((v) => v.level).filter(Boolean))].sort().map((l) => `<option>${esc(l)}</option>`).join("")}</select>
          ${anyScale ? '<select class="field" id="cv-scale" aria-label="Scale"><option value="">Every variable</option><option value="in">In a scale</option><option value="free">Rating columns in no scale</option></select>' : ""}
          <span class="muted" id="cv-count"></span>${nParts > 1 ? '<button class="btn" type="button" id="cv-all">Load all variables</button>' : ""}</div><div class="table-wrap" id="cv-table"></div>` : '<p class="muted">No data table of this study was read.</p>'}</section>
      ${scalesSection(scs, files, vs)}
      ${tasksSection(d.tasks || [], files, d.ptasks || [])}
      <section><h2>Files</h2><div class="table-wrap"><table><thead><tr><th>Path</th><th>Kind</th><th>Size</th><th>Rows</th><th>Variables</th>${anyKind ? "<th>Each row is</th>" : ""}<th>Get the file</th><th>In the archive</th></tr></thead><tbody>
        ${files.map((f) => `<tr><td class="path">${esc(f.p)}</td><td>${esc(f.k || "")}</td><td class="n">${fmtSize(f.s)}</td>
          <td class="n">${f.n != null ? fmtInt(f.n) : ""}</td><td class="n">${f.v ? fmtInt(f.v) : ""}</td>${anyKind ? `<td>${rowOf(f)}</td>` : ""}<td>${getFile(f, d.url)}</td>
          <td>${f.dl === false ? `<span class="chip warn">not downloaded</span> <span class="muted">${esc(f.dr || "")}</span>` : f.st === true ? '<span class="chip">stored</span>' : f.st === false ? `<span class="chip warn">not stored</span> <span class="muted">${esc(f.r || "")}</span>` : ""}</td></tr>`).join("")}
      </tbody></table></div></section>
      ${codeSection(d.code)}
      ${d.nrefs ? `<section id="cv-refs"><h2>References <span class="muted">(${fmtInt(d.nrefs)})</span></h2><p class="muted">Loading …</p></section>` : ""}
      ${studySection(d.study || [])}
    </article>`;
    window.scrollTo(0, 0);
    if (d.nrefs) showRefs(id).catch((e) => {
      const box = $("cv-refs");
      if (box) box.querySelector("p").textContent = `The references could not be loaded (${e.message || e}).`;
    });
    if (!total) return;

    const rows = () => {
      const ts = terms(st.q);
      const list = vs.map((v, i) => [v, i]).filter(([v]) => (!st.level || v.level === st.level) &&
        (!st.inScale || (st.inScale === "in" ? v.sc != null : !!v.fr)) &&
        (!ts.length || hit(((v.name || "") + " " + (v.label || "") + " " + (v.question || "")).toLowerCase(), ts)));
      $("cv-count").textContent = `${fmtInt(list.length)} of ${fmtInt(vs.length)}` + (vs.length < total ? ` loaded (the study has ${fmtInt(total)}; searching covers the loaded ones)` : "");
      $("cv-table").innerHTML = list.length ? `<table><thead><tr><th>Variable</th>${anySheet ? "<th>Sheet</th>" : ""}<th>Level</th><th>N</th><th>Missing</th><th>Summary</th><th>Label</th>${anyScale ? "<th>Scale</th>" : ""}<th>File</th></tr></thead><tbody>` +
        list.slice(0, st.limit).map(([v, i]) => {
          const s = v.stats || {};
          const open = st.open.has(i) || st.open.has(v.name);
          return `<tr class="var" data-i="${i}" aria-expanded="${open}" tabindex="0"><td class="vn">${esc(v.name)}</td>
            ${anySheet ? `<td>${esc(v.sheet || "")}</td>` : ""}<td>${v.level ? `<span class="chip">${esc(v.level)}</span>` : ""}</td>
            <td class="n">${fmtNum(s.n)}</td><td class="n">${s.n_missing ? fmtNum(s.n_missing) : '<span class="muted">0</span>'}</td>
            <td class="n">${summaryOf(v)}</td><td class="lab">${esc(v.label || v.question || "")}</td>
            ${anyScale ? `<td>${scaleChip(v, scs)}</td>` : ""}
            <td class="path">${v.file != null && files[v.file] ? esc(base(files[v.file].p)) : ""}</td></tr>${open ? varDetail(v, files, cols) : ""}`;
        }).join("") + "</tbody></table>" + (list.length > st.limit ? `<div class="more" style="padding:0 10px"><button class="btn" type="button" id="cv-more">Show more of ${fmtInt(list.length)}</button></div>` : "")
        : '<div class="empty">No variable matches.</div>';
    };
    rows();
    // a link to one variable: that variable opened, in the full list
    if (focusVar) {
      // (in a later part, when the study's variables are in parts)
      while (vs.findIndex((v) => v.name === focusVar) < 0 && await loadPart()) { /* the next part */ }
      if (vs.length > 2000) rows();
      const at = vs.findIndex((v) => v.name === focusVar);
      if (at >= st.limit) { st.limit = at + 1; rows(); }
      const tr = $("cv-table").querySelector(`tr.var[data-i="${at}"]`);
      if (tr) tr.scrollIntoView({ block: "center" });
    }
    $("cv-q").addEventListener("input", (e) => { st.q = e.target.value; st.limit = 200; rows(); });
    if ($("cv-all")) $("cv-all").addEventListener("click", async (e) => {
      const b = e.target;
      b.disabled = true;
      while (await loadPart()) { b.textContent = `Loading … ${fmtInt(vs.length)} of ${fmtInt(total)}`; rows(); }
      b.remove();
      rows();
    });
    $("cv-level").addEventListener("change", (e) => { st.level = e.target.value; st.limit = 200; rows(); });
    if ($("cv-scale")) $("cv-scale").addEventListener("change", (e) => { st.inScale = e.target.value; st.limit = 200; rows(); });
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

  // a variable's scale, as a chip: the scale's name, else its abbreviation;
  // a rating column in no scale is marked
  function scaleChip(v, scs) {
    if (v.sc != null && scs[v.sc]) {
      const s = scs[v.sc];
      v.scaleName = s.name || `no name (${s.abbr || s.items.slice(0, 2).join(", ")})`;
      return `<span class="chip" title="${esc(v.scaleName)}">${esc(s.name ? (s.abbr || s.name) : "no name")}</span>`;
    }
    return v.fr ? '<span class="chip warn">in no scale</span>' : "";
  }

  // the experimental tasks metacheck found in the study's trial-level data
  // files: name and where it came from, files, participants and trials, the
  // response time, accuracy and condition columns, the means over
  // participants, each condition, and the reliability
  function tasksSection(tks, files, inPaper) {
    // the tasks the paper names, also when no file could be tied to one
    const named = inPaper.length ? `<p class="muted">Tasks the paper names: ${inPaper.map((p) =>
      `${p.url ? `<a href="${esc(p.url)}" target="_blank" rel="noopener">${esc(p.name)}</a>` : esc(p.name)}${p.n ? ` (${fmtInt(p.n)} sentence${p.n === 1 ? "" : "s"})` : ""}`).join(", ")}</p>` : "";
    if (!tks.length) return named ? `<section><h2>Tasks</h2>${named}<p class="muted">No task was found in the study's files.</p></section>` : "";
    const fname = (i) => (i != null && files[i] ? base(files[i].p) : "");
    const st = (x, unit) => (x && x.mean != null ? meanSd(x.mean, x.sd, unit) : "");
    const rowsHtml = tks.map((t) => {
      const rt = t.rt || {}, acc = t.acc || {}, rel = t.rel || {}, tr = t.tr && typeof t.tr === "object" ? t.tr : { median: t.tr };
      const from = t.ns ? `<div class="muted" style="font-size:12px">${t.std ? "called" : "named"} ${t.std && t.name ? `${esc(t.name)} ` : ""}from ${esc(t.ns)}</div>` : "";
      const paper = t.pn ? `<div class="muted" style="font-size:12px">${t.conf === "low" ? "the task the paper names most; the files do not name it" : "the paper's name for it"}</div>` : "";
      const name = (t.std ? `${esc(t.std)}${t.url ? ` <a href="${esc(t.url)}" target="_blank" rel="noopener" style="font-size:12px">in the list of tasks</a>` : ""}${t.conf ? `<div class="muted" style="font-size:12px">${esc(t.conf)} confidence</div>` : ""}${paper}${from}`
        : t.pn ? `${esc(t.pn)}${paper}${t.name ? `<div style="font-size:12px">${esc(t.name)}</div>` : ""}${from}`
        : `<span class="muted">no name</span>${t.name ? `<div style="font-size:12px">${esc(t.name)}</div>` : ""}${from}`)
        + (t.sw ? `<div class="muted" style="font-size:12px">${esc(t.sw)}${t.prog ? `, program <span class="mono">${esc(base(t.prog))}</span>` : ""}</div>` : "");
      const own = (t.files || []).map(fname).filter(Boolean);
      const nf = t.nf || own.length;
      const fileCell = `${esc(own[0] || "")}${nf > 1 ? `<details><summary>${fmtInt(nf)} files</summary>${own.map(esc).join("<br>")}${nf > own.length ? `<br><span class="muted">and ${fmtInt(nf - own.length)} more</span>` : ""}</details>` : ""}`;
      const cols = [["participant", t.pv], ["response time", t.rtv], ["accuracy", t.accv], ["condition", t.condv]].filter((x) => x[1]);
      const conds = t.conds || [];
      const condCell = conds.length ? `<details><summary>${fmtInt(conds.length)} condition${conds.length === 1 ? "" : "s"}</summary>
        <table><thead><tr><th>Condition</th><th>Trials each</th><th>Response time</th><th>Accuracy</th></tr></thead><tbody>${conds.map((c) =>
          `<tr><td>${esc(c.name)}</td><td class="n">${c.tr != null ? fmtNum(c.tr) : ""}</td><td class="n">${st(c.rt, rt.unit)}</td><td class="n">${st(c.acc)}</td></tr>`).join("")}</tbody></table></details>` : "";
      const relCell = [rel.rt && rel.rt.coefficient != null ? `response time ${fmtNum(rel.rt.coefficient)}` : "",
        rel.acc && rel.acc.coefficient != null ? `accuracy ${fmtNum(rel.acc.coefficient)}` : "",
        rel.diff && rel.diff.coefficient != null ? `difference ${esc(rel.diff.name || "")} ${fmtNum(rel.diff.coefficient)}` : ""].filter(Boolean).join("<br>");
      return `<tr><td>${name}</td><td class="path">${fileCell}</td><td class="n">${t.n != null ? fmtInt(t.n) : ""}</td>
        <td class="n">${trialsOf(tr.median, tr.min, tr.max)}</td>
        <td>${cols.map(([k, v]) => `<div><span class="muted">${k}</span> <span class="mono">${esc(v)}</span></div>`).join("")}${condCell}</td>
        <td class="n">${st(rt, rt.unit)}</td><td class="n">${st(acc)}</td>
        <td>${relCell}${relCell && rel.method ? `<div class="muted" style="font-size:12px">${esc(rel.method)}</div>` : ""}</td></tr>`;
    }).join("");
    return `<section><h2>Tasks <span class="muted">(${fmtInt(tks.length)})</span></h2>${named}
      <div class="table-wrap"><table><thead><tr><th>Task</th><th>Files</th><th>Participants</th><th>Trials each</th><th>Columns</th><th>Response time, mean (SD)</th><th>Accuracy, mean (SD)</th><th>Reliability</th></tr></thead><tbody>${rowsHtml}</tbody></table></div>
      <p class="muted" style="font-size:13px;margin:6px 0 0">Found by metacheck in the files with one row per trial. The means and SDs are over participants. A task has a name when the paper or its files name a task of metacheck's list of tasks.</p>
    </section>`;
  }

  // the scales metacheck found in the study's data files: name and where it
  // came from, items, answers, reliability, reversed items, how the items were
  // scored (the scripts and stored score columns);
  // then the rating columns in no scale, by file
  function scalesSection(scs, files, vs) {
    const free = vs.filter((v) => v.fr);
    if (!scs.length && !free.length) return "";
    const fname = (i) => (i != null && files[i] ? base(files[i].p) : "");
    const NS = { manuscript: "the paper", matched: "metacheck's list of instruments", dictionary: "metacheck's list of instruments",
      task_matched: "metacheck's list of tasks", self_generated: "a language model", column_names: "its column names",
      topic: "the paper, after a topic (what it measures), not an instrument",
      unnamed_block: "", codebook: "the codebook" };
    const ev = (e) => e.source === "score column"
      ? `stored score <span class="mono">${esc(e.column || "")}</span>: ${esc(e.text || "")}`
      : `<span class="mono">${esc(e.file || "")}${e.line ? ":" + esc(e.line) : ""}</span> ${esc(e.kind || "")}: <span class="mono">${esc(e.text || "")}</span>`;
    // the occasions of one scale (the same items answered at W1, W2, ...),
    // which share its .osd file, are one row
    const units = [], unitOf = {};
    scs.forEach((s) => {
      if (s.oc && s.osd && unitOf[s.osd]) unitOf[s.osd].push(s);
      else { const u = [s]; units.push(u); if (s.oc && s.osd) unitOf[s.osd] = u; }
    });
    const alphaOf = (r) => `${r.alpha != null ? fmtNum(r.alpha) : ""}${r.omegaTotal != null ? ` <span class="muted">ω ${fmtNum(r.omegaTotal)}</span>` : ""}${r.nComplete != null ? `<div class="muted" style="font-size:12px">N ${fmtInt(r.nComplete)}</div>` : ""}`;
    const rowsHtml = units.map((u) => {
      const s = u[0], many = u.length > 1;
      const r = s.rel || {}, resp = s.resp || {};
      const name = (s.name ? `${esc(s.name)}${NS[s.ns] ? `<div class="muted" style="font-size:12px">named from ${esc(NS[s.ns])}${s.conf ? ` (${esc(s.conf)} confidence)` : ""}</div>` : ""}` : '<span class="muted">no name</span>')
        // its definition in the OpenScales format (build_index.py copy_osd())
        + (many ? `<div class="muted" style="font-size:12px">measured ${fmtInt(u.length)} times: ${u.map((x) => esc(x.oc)).join(", ")}</div>`
          : s.oc ? `<div class="muted" style="font-size:12px">measured at ${esc(s.oc)}</div>` : "")
        + (s.osd ? `<div style="font-size:12px"><a href="${esc(s.osd)}" download>OpenScales file (.osd)</a></div>` : "");
      const irr = s.irr ? Object.entries(s.irr).map(([k, x]) => `<span class="v">${esc(fmtNum(x))}</span><span class="mono">${esc(k)}</span>`).join("") : "";
      // the items' wording, from the scale's OpenScales record (build_index.py copy_osd())
      const wd = s.wd && (s.items || []).some((it) => s.wd[it]) ? s.wd : null;
      const more = (s.ev || []).length || irr || s.by || wd || many ? `<details><summary>${wd ? "wording and details" : "details"}</summary>
        ${many ? `<div><b>Columns at each occasion</b><ul>${u.map((x) => `<li>${esc(x.oc)}: <span class="mono">${esc((x.items || []).join(", "))}</span></li>`).join("")}</ul></div>` : ""}
        ${wd ? `<div><b>Wording</b><ul>${s.items.filter((it) => wd[it]).map((it) => `<li><span class="mono">${esc(it)}</span> ${esc(wd[it])}</li>`).join("")}</ul></div>` : ""}
        ${(s.ev || []).length ? `<div><b>Scored as one in</b><ul>${s.ev.map((e) => `<li>${ev(e)}</li>`).join("")}</ul></div>` : ""}
        ${irr ? `<div><b>Each item's correlation with the rest</b><div class="codes">${irr}</div></div>` : ""}
        ${s.by ? `<div class="muted">Proposed by: ${esc(s.by)}${s.p != null ? `; probability that it is a scale ${fmtNum(s.p)}` : ""}</div>` : ""}
        </details>` : "";
      const fnames = [...new Set(u.map((x) => fname(x.file)))];
      return `<tr><td>${name}</td><td class="path">${fnames.map(esc).join("<br>")}</td><td class="n">${fmtInt(s.k)}${s.refk && s.refk !== s.k ? ` <span class="muted">(${fmtInt(s.refk)} published)</span>` : ""}</td>
        <td><span class="mono">${esc((s.items || []).join(", "))}</span>${more}</td>
        <td class="n">${range(resp.min, resp.max)}${(s.ans || []).length ? `<div class="muted" style="font-size:12px;text-align:left">${s.ans.map(([v, t]) => `${esc(fmtNum(v))} = ${esc(t)}`).join("<br>")}</div>` : ""}</td>
        <td class="n">${many ? u.map((x) => `<div><span class="muted">${esc(x.oc)}</span> ${alphaOf(x.rel || {})}</div>`).join("") : alphaOf(r)}</td>
        <td>${(s.rev || []).length ? `<span class="mono">${esc(s.rev.join(", "))}</span>` : ""}</td>
        <td>${esc(s.sc || "")}</td></tr>`;
    }).join("");
    const byFile = {};
    free.forEach((v) => { const f = fname(v.file); (byFile[f] = byFile[f] || []).push(v.name); });
    return `<section><h2>Scales <span class="muted">(${fmtInt(units.length)})</span></h2>
      ${scs.length ? `<div class="table-wrap"><table><thead><tr><th>Scale</th><th>File</th><th>Items</th><th>Item names</th><th>Answers</th><th>α</th><th>Reversed</th><th>Scored as</th></tr></thead><tbody>${rowsHtml}</tbody></table></div>` : '<p class="muted">No scale was found in the data files.</p>'}
      ${free.length ? `<h4>Rating columns in no scale <span class="muted">(${fmtInt(free.length)})</span></h4><dl class="kv">${Object.entries(byFile).map(([f, ns]) => `<dt class="path">${esc(f)}</dt><dd><span class="mono">${esc(ns.join(", "))}</span></dd>`).join("")}</dl>` : ""}
    </section>`;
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
      ${kv("R packages its references do not name", (code.unnamed || []).length ? `<span class="unknown">${code.unnamed.map(esc).join(", ")}</span>` : "")}
    </dl><p class="muted" style="font-size:13px;margin:6px 0 0">Found with patterns in the code, not by running it: a call in a comment counts too, and a file name built while the code runs is missed.${(code.unnamed || []).length ? " A package counts as named when its name is a word in a reference's title, printed text or address, and a package of the tidyverse when the tidyverse is cited; a package whose name is also an ordinary word (car, here, scales) can count as named by a title that uses the word." : ""}</p></section>`;
  }

  // the works the study's paper cites (data/crate/<id>.refs.json.zst), each
  // as Crossref describes it or as read from the paper, with the reference as
  // the paper prints it, and how many other studies here cite it
  async function showRefs(id) {
    const refs = await getZst(`data/crate/${encodeURIComponent(id)}.refs.json.zst`);
    const box = $("cv-refs");
    if (!box) return;
    const nc = refs.filter((r) => r.s === "c").length;
    const item = (r) => {
      const where = [r.j && `<i>${fmtText(r.j)}</i>`, r.v && esc(r.v) + (r.i ? `(${esc(r.i)})` : ""), r.pg && esc(r.pg)].filter(Boolean).join(", ");
      const others = r.n > 1 ? `<a href="#/cites/${encodeURIComponent(r.d || plainTitle(r.t || r.x))}">cited by ${fmtInt(r.n - 1)} other ${r.n > 2 ? "studies" : "study"} here</a>` : "";
      const link = r.d ? doiLink(r.d) : r.u && /^https?:\/\//.test(r.u) ? `<a href="${esc(r.u)}" rel="noopener">${esc(r.u)}</a>` : "";
      return `<li><div class="ref-t">${r.t ? fmtTitle(r.t) : `<span class="muted">${fmtText(r.x || "no title")}</span>`}</div>
        <div class="ref-m">${[(r.a || []).length ? fmtText(r.a.slice(0, 6).join("; ") + (r.a.length > 6 ? "; et al." : "")) : "", r.y && esc(r.y), where, link, others].filter(Boolean).join(" · ")}</div>
        ${r.x && r.t ? `<details class="ref-x"><summary>${r.s === "c" ? "matched in Crossref; as the paper prints it" : "as the paper prints it"}</summary><div>${esc(r.x)}</div></details>` : ""}</li>`;
    };
    box.innerHTML = `<h2>References <span class="muted">(${fmtInt(refs.length)})</span></h2>
      <p class="muted" style="font-size:13px;margin:0 0 8px">${fmtInt(nc)} of them were matched in Crossref and are described as Crossref gives them, the others as read from the paper. A match can be wrong: each shows the reference as the paper prints it.</p>
      <ol class="refs">${refs.map(item).join("")}</ol>`;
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

  // Clear selection: the search, the source and the filters of every tab, back
  // to how the page opens (the tab stays)
  function clearAll() {
    Object.assign(S, { q: "", src: "", facets: {}, ext: "", pkg: "", pkgShown: "", level: 0, type: 0, role: 0, concept: 0,
      unit: 0, shape: 0, hasCodes: false, hasLabel: false, minN: null, mLo: null, mHi: null, codeLang: "", scKind: "", tkKind: "",
      rgReg: "", rgIn: "", rgKind: "", rgProsp: "", rgY0: null, rgY1: null, rgN0: null, rgN1: null, rgSort: "", rgGrp: "1" });
    for (const id of ["q", "src", "level", "type", "role", "concept", "unit", "shape", "min-n", "m-lo", "m-hi", "code-lang", "sc-kind", "tk-kind",
      "rg-reg", "rg-in", "rg-kind", "rg-prosp", "rg-y0", "rg-y1", "rg-n0", "rg-n1", "rg-sort"]) {
      const el = $(id);
      if (el.tagName === "SELECT") el.selectedIndex = 0; else el.value = "";
    }
    $("has-codes").checked = false;
    $("has-label").checked = false;
    S.limit = PAGE[S.tab];
    // (a link to the studies that cite a work is a search too)
    if (location.hash.startsWith("#/cites/")) history.replaceState(null, "", location.pathname + location.search);
    render();
  }

  // ── routing and events ──────────────────────────────────────────────────────
  function route() {
    const m = /^#\/s\/([^/]+)(?:\/(.+))?$/.exec(location.hash);
    if (m) { showCrate(decodeURIComponent(m[1]), m[2] ? decodeURIComponent(m[2]) : null); return; }
    // the studies that cite a work: the references, searched for its DOI or title
    const w = /^#\/cites\/(.+)$/.exec(location.hash);
    if (w) { S.tab = "refs"; S.q = decodeURIComponent(w[1]); $("q").value = S.q; S.limit = PAGE.refs; }
    $("crate-view").hidden = true;
    $("search-view").hidden = false;
    render();
  }
  window.addEventListener("hashchange", route);

  let timer = null;
  // (each change is kept at once and only the drawing waits, so that a change
  // in one field is not lost when another is typed in within the 200 ms)
  const later = (fn) => { fn(); clearTimeout(timer); timer = setTimeout(() => { S.limit = PAGE[S.tab]; render(); }, 200); };
  const now = (fn) => { fn(); S.limit = PAGE[S.tab]; render(); };
  const numberOf = (el) => (el.value.trim() === "" || !isFinite(Number(el.value)) ? null : Number(el.value));
  $("q").addEventListener("input", (e) => later(() => { S.q = e.target.value; }));
  $("clear-all").addEventListener("click", clearAll);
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
  [["level", "level"], ["type", "type"], ["role", "role"], ["concept", "concept"], ["unit", "unit"], ["shape", "shape"]].forEach(([id, key]) =>
    $(id).addEventListener("change", (e) => now(() => { S[key] = Number(e.target.value) || 0; })));
  $("has-codes").addEventListener("change", (e) => now(() => { S.hasCodes = e.target.checked; }));
  $("has-label").addEventListener("change", (e) => now(() => { S.hasLabel = e.target.checked; }));
  $("min-n").addEventListener("input", (e) => later(() => { S.minN = numberOf(e.target); }));
  $("m-lo").addEventListener("input", (e) => later(() => { S.mLo = numberOf(e.target); }));
  $("m-hi").addEventListener("input", (e) => later(() => { S.mHi = numberOf(e.target); }));
  $("tab-studies").addEventListener("click", () => { S.tab = "studies"; S.limit = PAGE.studies; render(); });
  $("tab-vars").addEventListener("click", () => { S.tab = "vars"; S.limit = PAGE.vars; render(); });
  $("tab-code").addEventListener("click", () => { S.tab = "code"; S.limit = PAGE.code; render(); });
  $("tab-refs").addEventListener("click", () => { S.tab = "refs"; S.limit = PAGE.refs; render(); });
  $("tab-scales").addEventListener("click", () => { S.tab = "scales"; S.limit = PAGE.scales; render(); });
  $("tab-tasks").addEventListener("click", () => { S.tab = "tasks"; S.limit = PAGE.tasks; render(); });
  $("tab-regs").addEventListener("click", () => { S.tab = "regs"; S.limit = PAGE.regs; render(); });
  // registrations
  [["rg-reg", "rgReg"], ["rg-in", "rgIn"], ["rg-kind", "rgKind"], ["rg-prosp", "rgProsp"], ["rg-sort", "rgSort"]].forEach(([id, key]) =>
    $(id).addEventListener("change", (e) => now(() => {
      S[key] = e.target.value;
      // a registry, or a field only preregistrations have, shows its group
      if (key === "rgReg" && regGroups && regInfo[Number(S.rgReg)]) S.rgGrp = String(regInfo[Number(S.rgReg)].grp);
      if (key === "rgIn" && PREREG_IN.includes(S.rgIn)) S.rgGrp = "1";
    })));
  $("results").addEventListener("click", (e) => {
    const b = e.target.closest("[data-grp]");
    if (b && b.tagName === "BUTTON") now(() => { S.rgGrp = b.dataset.grp; });
  });
  [["rg-y0", "rgY0"], ["rg-y1", "rgY1"], ["rg-n0", "rgN0"], ["rg-n1", "rgN1"]].forEach(([id, key]) =>
    $(id).addEventListener("input", (e) => later(() => { S[key] = numberOf(e.target); })));
  // a registration's interventions and outcomes, or a preregistration's answers,
  // read when its details are opened
  $("results").addEventListener("toggle", (e) => {
    const d = e.target;
    if (d.open && d.dataset && d.dataset.reg && !d.dataset.loaded) showRegDetails(d);
  }, true);
  $("sc-kind").addEventListener("change", (e) => now(() => { S.scKind = e.target.value; }));
  $("tk-kind").addEventListener("change", (e) => now(() => { S.tkKind = e.target.value; }));
  $("code-lang").addEventListener("change", (e) => now(() => { S.codeLang = e.target.value; }));
  $("results").addEventListener("click", (e) => {
    const b = e.target.closest("[data-text]");
    if (b) showCodeText(b).catch((err) => { b.textContent = `The file could not be loaded (${err.message || err})`; });
  });
  $("results").addEventListener("click", (e) => { if (e.target.closest("[data-more]")) { S.limit += PAGE[S.tab]; render(); } });

  start();
})();
