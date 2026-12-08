"""What a study's code does, from its code.jsonl.gz (see extract_code.py).

features(records) gives, for one study:
  langs     the languages of its code files
  packages  the packages its code loads: R's library(), require(), p_load()
            and pkg::, Python's import and from ... import (top-level names)
  r_packages  of those, the ones R code loads (without R's base packages)
  methods   the kinds of analysis it runs (see METHODS), told by the functions
            and commands its code calls
  reads     the names of the data files its code reads (read.csv("x.csv"),
            pd.read_csv("x.csv"), GET FILE='x.sav', use "x.dta", ...), without
            those its code writes itself
  writes    the names of the files its code writes (write.csv(d, "x.csv"), ...)

These are found with patterns, not by running or parsing the code: a call in
a comment counts too, and a call built at run time is missed.
"""
import re

# a kind of analysis, and the calls that show it, per language family
# ("r" also covers R Markdown and Quarto, "py" Python and Jupyter)
METHODS = {
    "mixed models": {
        "r": r"\b(g?lmer|lme|glmmTMB|glmmPQL|mixed|nlme::lme|lmer_alt)\s*\(",
        "py": r"\b(mixedlm|MixedLM|BinomialBayesMixedGLM)\b",
        "spss": r"^\s*(MIXED|GENLINMIXED)\b",
        "stata": r"^\s*(mixed|melogit|mepoisson|meglm|xtmixed|xtmelogit)\b",
    },
    "Bayesian models": {
        "r": r"\b(brm|stan|stan_glm|stan_glmer|stan_lmer|ulam|quap|MCMCglmm|jags|jags\.model|ttestBF|anovaBF|lmBF|generalTestBF|correlationBF|contingencyTableBF|proportionBF|bcfa|bsem|blavaan)\s*\(",
        "py": r"\b(pymc|pm\.Model|bambi|bmb\.Model|cmdstanpy|pystan)\b",
    },
    "SEM and factor analysis": {
        "r": r"\b(sem|cfa|growth|lavaan|fa|principal|omega|efa|psych::fa)\s*\(",
        "py": r"\b(semopy|FactorAnalyzer|factor_analyzer)\b",
        "spss": r"^\s*FACTOR\b",
        "stata": r"^\s*(sem|gsem|factor)\b",
        "mplus": r".",
    },
    "meta-analysis": {
        "r": r"\b(rma|rma\.uni|rma\.mv|escalc|metagen|metabin|metacont|robu|puniform|pcurve)\s*\(",
        "stata": r"^\s*(meta|metan)\b",
    },
    "regression": {
        "r": r"\b(lm|glm|glm\.nb|polr|multinom|lm_robust|feols|felm)\s*\(",
        "py": r"\b(smf\.(ols|logit|glm|probit)|sm\.(OLS|GLM|Logit)|LinearRegression|LogisticRegression)\b",
        "spss": r"^\s*(REGRESSION|LOGISTIC\s+REGRESSION|GENLIN|NOMREG|PLUM)\b",
        "stata": r"^\s*(regress|reg|logit|logistic|probit|ologit|poisson|nbreg|xtreg|areg|reghdfe|ivreg2?)\b",
    },
    "ANOVA": {
        "r": r"\b(aov|anova_test|aov_ez|aov_car|aov_4|ezANOVA|Anova)\s*\(",
        "py": r"\b(f_oneway|anova_lm|pg\.(anova|rm_anova|mixed_anova)|AnovaRM)\b",
        "spss": r"^\s*(UNIANOVA|ONEWAY|MANOVA|GLM)\b",
        "stata": r"^\s*(anova|oneway|manova)\b",
    },
    "t-tests": {
        "r": r"\b(t\.test|t_test|pairwise\.t\.test)\s*\(",
        "py": r"\b(ttest_ind|ttest_rel|ttest_1samp|pg\.ttest)\b",
        "spss": r"^\s*T-TEST\b",
        "stata": r"^\s*ttest\b",
    },
    "correlation": {
        "r": r"\b(cor\.test|cor|rcorr|corr\.test)\s*\(",
        "py": r"\b(pearsonr|spearmanr|kendalltau|\.corr\(|pg\.corr)\b",
        "spss": r"^\s*(CORRELATIONS|NONPAR\s+CORR)\b",
        "stata": r"^\s*(pwcorr|corr|correlate|spearman)\b",
    },
    "chi-square tests": {
        "r": r"\b(chisq\.test|fisher\.test)\s*\(",
        "py": r"\b(chi2_contingency|chisquare|fisher_exact)\b",
        "spss": r"^\s*CROSSTABS\b",
        "stata": r"^\s*tab(ulate)?\b.*\bchi2\b",
    },
    "non-parametric tests": {
        "r": r"\b(wilcox\.test|kruskal\.test|friedman\.test)\s*\(",
        "py": r"\b(mannwhitneyu|wilcoxon|kruskal|friedmanchisquare)\b",
        "spss": r"^\s*NPAR\s+TESTS\b",
        "stata": r"^\s*(ranksum|signrank|kwallis)\b",
    },
    "mediation and moderation": {
        "r": r"\b(mediate|PROCESS|process|indirect|sobel)\s*\(|:=",
        "spss": r"^\s*process\b",
    },
    "power analysis": {
        "r": r"\b(pwr\.[a-z0-9.]+|power\.t\.test|power\.prop\.test|power\.anova\.test|powerSim|ANOVA_power|ANOVA_exact|wp\.[a-z.]+)\s*\(",
        "py": r"\b(TTestIndPower|TTestPower|FTestAnovaPower|NormalIndPower|solve_power)\b",
        "stata": r"^\s*power\b",
    },
    "equivalence tests": {
        "r": r"\b(TOSTtwo|TOSTpaired|TOSTone|tsum_TOST|t_TOST|boot_t_TOST|equivalence_test|TOSTER)\b",
        "stata": r"^\s*tostt",
    },
    "reliability": {
        # (alpha() also sets a colour's transparency, scales::alpha("red", 0.5):
        # only psych::alpha, or alpha( on something that is not a quoted colour)
        "r": r"\b(psych::alpha|cronbach|icc|ICC|splitHalf|omega)\s*\(|(?<![:\w.])alpha\s*\(\s*(?![\"'#]|col)",
        "py": r"\b(cronbach_alpha|pg\.cronbach_alpha|intraclass_corr)\b",
        "spss": r"^\s*RELIABILITY\b",
        "stata": r"^\s*alpha\b",
    },
    "machine learning": {
        "r": r"\b(randomForest|ranger|xgboost|glmnet|cv\.glmnet|train|svm|keras|torch)\s*\(",
        "py": r"\b(sklearn|xgboost|lightgbm|tensorflow|torch|keras)\b",
    },
}
FAMILY = {"R": "r", "R Markdown": "r", "Quarto": "r", "Python": "py", "Jupyter": "py",
          "SPSS": "spss", "Stata": "stata", "Mplus": "mplus"}
COMPILED = {m: {f: re.compile(p, re.M | (re.I if f in ("spss", "stata") else 0)) for f, p in d.items()}
            for m, d in METHODS.items()}

R_PKG = re.compile(r"\b(?:library|require|requireNamespace)\s*\(\s*[\"']?([A-Za-z][A-Za-z0-9.]*)")
R_PLOAD = re.compile(r"\bp_load\s*\(([^)]*)\)")
R_NS = re.compile(r"\b([A-Za-z][A-Za-z0-9.]*)::")
PY_IMPORT = re.compile(r"^\s*(?:import\s+([A-Za-z_][\w.]*(?:\s*,\s*[A-Za-z_][\w.]*)*)|from\s+([A-Za-z_][\w.]*)\s+import)", re.M)
# the file a call reads: its first quoted argument
READS = re.compile(
    r"\b(?:read\.(?:csv2?|table|delim|spss|dta|xlsx?)|read_(?:csv2?|tsv|delim|excel|xlsx?|sav|dta|sas|spss|rds|feather|parquet)"
    r"|readRDS|load|fread|readxl::read_excel|haven::read_\w+|import|read\.xport|pd\.read_\w+|np\.load(?:txt)?|loadmat|open)"
    r"\s*\(\s*(?:file\s*=\s*)?[\"']([^\"'\n]{3,200})[\"']"
    r"|^\s*GET\s+(?:FILE|DATA[^=]*FILE)\s*=\s*[\"']([^\"'\n]{3,200})[\"']"
    r"|^\s*(?:use|import\s+delimited|insheet\s+using)\s+[\"']?([^\"',\n]{3,200}?\.(?:dta|csv|txt|xlsx?))",
    re.M | re.I)
# the file a call writes: a quoted argument of a writing call
WRITES = re.compile(
    r"\b(?:write\.(?:csv2?|table|xlsx?|foreign)|write_(?:csv2?|tsv|delim|excel|xlsx?|sav|dta|rds|feather|parquet)"
    r"|saveRDS|save|fwrite|writexl::write_xlsx|haven::write_\w+|export|\.to_(?:csv|excel|pickle|parquet|feather|stata|json)"
    r"|np\.save(?:txt|z)?|savemat)\s*\([^\n]*?[\"']([^\"'\n]{3,200}\.\w{2,8})[\"']"
    r"|^\s*SAVE\s+OUTFILE\s*=\s*[\"']([^\"'\n]{3,200})[\"']"
    r"|^\s*(?:save|export\s+delimited\s+using|outsheet\s+using)\s+[\"']?([^\"',\n]{3,200}?\.(?:dta|csv|txt|xlsx?))",
    re.M | re.I)
R_BASE = {"base", "stats", "utils", "methods", "graphics", "grDevices", "datasets", "tools", "parallel", "grid", "splines"}
DATA_EXT = re.compile(r"\.(csv|tsv|txt|dat|xlsx?|ods|sav|zsav|por|dta|rds|rdata|rda|json|feather|parquet|sas7bdat|xpt|mat|npy|npz|pkl|pickle|h5)$", re.I)


def features(records):
    langs, packages, methods, reads, writes = set(), set(), set(), set(), set()
    r_packages = set()
    for r in records:
        lang, text = r.get("lang"), r.get("text") or ""
        langs.add(lang)
        fam = FAMILY.get(lang)
        if lang == "Jupyter" and (r.get("kernel") or "").lower().startswith("r"):
            fam = "r"
        if fam == "r":
            r_packages.update(R_PKG.findall(text))
            for group in R_PLOAD.findall(text):
                r_packages.update(re.findall(r"[A-Za-z][A-Za-z0-9.]*", group))
            r_packages.update(R_NS.findall(text))
        elif fam == "py":
            for a, b in PY_IMPORT.findall(text):
                for name in (a.split(",") if a else [b]):
                    packages.add(name.strip().split(".")[0])
        if fam:
            for m, by in COMPILED.items():
                rx = by.get(fam)
                if rx and rx.search(text):
                    methods.add(m)
        for groups in READS.findall(text):
            name = next((g for g in groups if g), "")
            name = name.replace("\\", "/").rsplit("/", 1)[-1].strip()
            if DATA_EXT.search(name):
                reads.add(name)
        for groups in WRITES.findall(text):
            name = next((g for g in groups if g), "")
            writes.add(name.replace("\\", "/").rsplit("/", 1)[-1].strip().lower())
    r_packages = {p for p in r_packages if p not in R_BASE and len(p) > 1}
    packages = {p for p in packages if p not in R_BASE and len(p) > 1} | r_packages
    # a file the code writes itself is no file it needs from elsewhere
    return {"langs": sorted(l for l in langs if l), "packages": sorted(packages, key=str.lower),
            "r_packages": sorted(r_packages, key=str.lower),
            "methods": sorted(methods), "reads": sorted(r for r in reads if r.lower() not in writes),
            "writes": sorted(writes)}
