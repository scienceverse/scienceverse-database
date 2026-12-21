"""The database of the experimental tasks metacheck found in the studies'
trial-level data files, which the website queries in the browser, as it
queries the scales (build_scales_db.py). It is not offered for download in
one file.

build(rows, out_dir) writes, in out_dir:
  tasks.<h>.sqlite3.000.png, ... the database, cut into chunks of CHUNK bytes
                                (.png and <h>, the content tag: see
                                build_code_db.py)
  tasks.json                    how the website opens it
`rows` is a list of (study index in crates.json, the study's detail as
build_index.read_crate() gives it, the task).

Database tables:
  studies(study, study_id, src, source, title, doi, url)
        one row per study with tasks; `study` is its place in crates.json
  tasks(task_id, study, study_id, src, data_file, n_files, name, name_source,
        standard_name, name_confidence, name_in_paper, standard_url, software, program,
        n_participants, trials_median, trials_min, trials_max,
        practice_trials, n_blocks, n_stimuli, n_response_options,
        participant_variable, rt_variable, accuracy_variable,
        condition_variable, conditions, rt_mean, rt_sd, rt_unit,
        accuracy_mean, accuracy_sd, accuracy_chance, reliability_rt,
        reliability_accuracy, no_response, faster_than_200ms,
        n_summary_columns, phases, n_version_files, group_key)
        one row per task. `name` is the name metacheck gave it (from the
        program, a column that names the task, or the names of its files),
        `standard_name` its name in metacheck's list of tasks (the Cognitive
        Atlas with additions), for a task that has one, with the list's page
        (`standard_url`). `name_confidence` says how sure the standard name
        is: "high" and "medium" for a name in the names of the task's files,
        "low" for the one task the paper names, given to a task whose files
        name none. `name_in_paper` is the name the paper gives the task, when
        the name came from the paper: a standard name, or the paper's own
        words ("heart rate discrimination task"). `data_file` is the first of its files and `n_files`
        how many it has (mostly one per participant). `conditions` are the
        values of the condition column ("; " between). The means and SDs are
        over participants. `phases` are the phases of the task that a column of
        its files names (learning and test; "; " between), and
        `n_version_files` how many other files hold the same trials in
        another version (processed, with exclusions, a copy), which are not
        tasks of their own. `group_key` is the same for every task with one
        standard name, and of its own for a task without one (the tasks of
        one study that share the paper's name for them, or else their own
        name, are one group)
  task_conditions(task_id, position, name, trials_per_participant, rt_mean,
        rt_sd, accuracy_mean, accuracy_sd)
        each condition of a task, with its means over participants
  task_text
        FTS5 without the texts themselves (content=''), rowid = task_id, with
        the scales' search rules. Its text is the three names, every task
        the study's paper names, the software,
        the names of the response time, accuracy and condition columns, the
        conditions and the data file's name.
"""
import json
import os
import sqlite3

from build_code_db import chunk_file, remove_chunks

CHUNK = 10 * 1024 * 1024
PAGE = 1024
# the chunks' extension: a type GitHub Pages does not compress (build_code_db.py)
SUFFIX = ".png"


def is_named(t):
    """Whether a task has a name of metacheck's list of tasks (a standard
    name); its other name is one of the study's own files, columns or
    program."""
    return bool(t.get("std"))


def stat(x, key):
    """A number of a record of statistics ({"mean": ..., "sd": ...}), None
    without one."""
    v = x.get(key) if isinstance(x, dict) else None
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def whole(x):
    """One number of a count that the crate gives as a number or as its
    median, lowest and highest over participants."""
    if isinstance(x, dict):
        x = x.get("median")
    return x if isinstance(x, (int, float)) and not isinstance(x, bool) else None


def task_fields(d, t):
    """What the databases say of task `t` of the study whose detail is `d`."""
    files = d.get("files") or []
    own = [files[i].get("p") for i in t.get("files") or [] if isinstance(i, int) and 0 <= i < len(files)]
    tr = t.get("tr") if isinstance(t.get("tr"), dict) else {"median": t.get("tr")}
    rel = t.get("rel") if isinstance(t.get("rel"), dict) else {}
    conds = [c for c in t.get("conds") or [] if isinstance(c, dict)]
    one = lambda x: x if isinstance(x, str) and x else None
    return {"data_file": own[0] if own else None, "n_files": whole(t.get("nf")),
            "name": one(t.get("name")), "name_source": one(t.get("ns")),
            "standard_name": one(t.get("std")), "name_confidence": one(t.get("conf")),
            "name_in_paper": one(t.get("pn")),
            "standard_url": one(t.get("url")), "software": one(t.get("sw")), "program": one(t.get("prog")),
            "n_participants": whole(t.get("n")), "trials_median": whole(tr.get("median")),
            "trials_min": whole(tr.get("min")), "trials_max": whole(tr.get("max")),
            "practice_trials": whole(t.get("ptr")), "n_blocks": whole(t.get("blocks")),
            "n_stimuli": whole(t.get("stim")), "n_response_options": whole(t.get("ro")),
            "participant_variable": one(t.get("pv")), "rt_variable": one(t.get("rtv")),
            "accuracy_variable": one(t.get("accv")), "condition_variable": one(t.get("condv")),
            "conditions": [str(c.get("name")) for c in conds if c.get("name") is not None],
            "rt_mean": stat(t.get("rt"), "mean"), "rt_sd": stat(t.get("rt"), "sd"),
            "rt_unit": one((t.get("rt") or {}).get("unit")) if isinstance(t.get("rt"), dict) else None,
            "accuracy_mean": stat(t.get("acc"), "mean"), "accuracy_sd": stat(t.get("acc"), "sd"),
            "accuracy_chance": stat(t.get("acc"), "chance"),
            "reliability_rt": stat(rel.get("rt"), "coefficient"),
            "reliability_accuracy": stat(rel.get("acc"), "coefficient"),
            "no_response": whole(t.get("nores")), "faster_than_200ms": whole(t.get("fast")),
            "n_summary_columns": whole(t.get("sums")),
            "phases": [str(p) for p in t.get("ph") or []], "n_version_files": whole(t.get("nv")),
            "condition_rows": [(n, str(c.get("name")) if c.get("name") is not None else None, whole(c.get("tr")),
                                stat(c.get("rt"), "mean"), stat(c.get("rt"), "sd"),
                                stat(c.get("acc"), "mean"), stat(c.get("acc"), "sd"))
                               for n, c in enumerate(conds, 1)]}


# the columns of the table tasks after task_id, study, study_id and src, in order
TASK_COLUMNS = ["data_file", "n_files", "name", "name_source", "standard_name", "name_confidence",
                "name_in_paper", "standard_url", "software", "program", "n_participants", "trials_median", "trials_min",
                "trials_max", "practice_trials", "n_blocks", "n_stimuli", "n_response_options",
                "participant_variable", "rt_variable", "accuracy_variable", "condition_variable",
                "conditions", "rt_mean", "rt_sd", "rt_unit", "accuracy_mean", "accuracy_sd",
                "accuracy_chance", "reliability_rt", "reliability_accuracy", "no_response",
                "faster_than_200ms", "n_summary_columns", "phases", "n_version_files"]


def task_values(x):
    """The values of TASK_COLUMNS for task_fields() `x`."""
    return [("; ".join(x[k]) or None) if k in ("conditions", "phases") else x[k] for k in TASK_COLUMNS]


def group_key(study, task_id, x):
    """What the tasks shown together share: a standard name, else within
    their study the paper's name for them, else their own name, else
    nothing."""
    if x["standard_name"]:
        return "n:" + x["standard_name"].lower()
    if x["name_in_paper"]:
        return f"p:{study}:{x['name_in_paper'].lower()}"
    return f"o:{study}:{x['name'].lower()}" if x["name"] else f"u:{task_id}"


def build(rows, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    remove_chunks(out_dir, "tasks")
    db_path = os.path.join(out_dir, "tasks.sqlite3")
    con = sqlite3.connect(db_path)
    con.execute(f"PRAGMA page_size = {PAGE}")
    con.execute("PRAGMA journal_mode = OFF")
    con.executescript("""
        CREATE TABLE studies (study INTEGER PRIMARY KEY, study_id TEXT, src TEXT, source TEXT,
          title TEXT, doi TEXT, url TEXT);
        CREATE TABLE tasks (task_id INTEGER PRIMARY KEY, study INTEGER, study_id TEXT, src TEXT,
          data_file TEXT, n_files INTEGER, name TEXT, name_source TEXT, standard_name TEXT,
          name_confidence TEXT, name_in_paper TEXT, standard_url TEXT, software TEXT, program TEXT,
          n_participants INTEGER, trials_median REAL, trials_min REAL, trials_max REAL,
          practice_trials REAL, n_blocks REAL, n_stimuli REAL, n_response_options REAL,
          participant_variable TEXT, rt_variable TEXT, accuracy_variable TEXT,
          condition_variable TEXT, conditions TEXT, rt_mean REAL, rt_sd REAL, rt_unit TEXT,
          accuracy_mean REAL, accuracy_sd REAL, accuracy_chance REAL, reliability_rt REAL,
          reliability_accuracy REAL, no_response REAL, faster_than_200ms REAL,
          n_summary_columns INTEGER, phases TEXT, n_version_files INTEGER, group_key TEXT);
        CREATE TABLE task_conditions (task_id INTEGER, position INTEGER, name TEXT,
          trials_per_participant REAL, rt_mean REAL, rt_sd REAL, accuracy_mean REAL, accuracy_sd REAL);
    """)
    con.execute("CREATE VIRTUAL TABLE task_text USING fts5(text, content = '', "
                "tokenize = \"unicode61\")")

    seen = set()
    for task_id, (study, d, t) in enumerate(rows, 1):
        if study not in seen:
            seen.add(study)
            con.execute("INSERT INTO studies VALUES (?, ?, ?, ?, ?, ?, ?)",
                        (study, d.get("id"), d.get("src"), d.get("src_label"), d.get("title"), d.get("doi"),
                         d.get("url") if isinstance(d.get("url"), str) else None))
        x = task_fields(d, t)
        con.execute("INSERT INTO tasks VALUES (" + ", ".join("?" * (5 + len(TASK_COLUMNS))) + ")",
                    [task_id, study, d.get("id"), d.get("src")] + task_values(x) + [group_key(study, task_id, x)])
        con.executemany("INSERT INTO task_conditions VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                        [(task_id,) + c for c in x["condition_rows"]])
        # (every task the paper names: a search for "visual search" finds the
        # tasks of a study whose files are called "sbj1")
        in_paper = [p["name"] for p in d.get("ptasks") or [] if isinstance(p.get("name"), str)]
        names = [x["name"] or "", x["standard_name"] or "", x["name_in_paper"] or "", x["software"] or "",
                 x["rt_variable"] or "", x["accuracy_variable"] or "", x["condition_variable"] or ""] \
            + x["conditions"] + in_paper
        text = " ".join(names + [os.path.basename(x["data_file"] or "")])
        con.execute("INSERT INTO task_text (rowid, text) VALUES (?, ?)", (task_id, text))
    # what the Tasks tab counts and groups by, and filters on (app.js renderTasks)
    con.execute("CREATE INDEX tasks_group ON tasks (group_key, standard_name, study, src)")
    con.execute("CREATE INDEX tasks_study ON tasks (study)")
    con.execute("CREATE INDEX conditions_task ON task_conditions (task_id)")
    con.execute("INSERT INTO task_text (task_text) VALUES ('optimize')")
    con.commit()
    con.execute("VACUUM")
    con.close()

    size = os.path.getsize(db_path)
    name, parts = chunk_file(db_path, "tasks", out_dir)
    config = {"serverMode": "chunked", "requestChunkSize": PAGE * 4, "databaseLengthBytes": size,
              "serverChunkSize": CHUNK, "urlPrefix": f"data/tasks/{name}", "suffixLength": 3,
              "urlSuffix": SUFFIX, "tasks": len(rows), "studies": len(seen)}
    with open(os.path.join(out_dir, "tasks.json"), "w", encoding="utf-8") as f:
        json.dump(config, f)
    print(f"tasks database: {len(rows)} tasks of {len(seen)} studies; {size / 1e6:.1f} MB in {parts} chunks",
          flush=True)
    return config
