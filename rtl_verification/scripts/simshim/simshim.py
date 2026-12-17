#!/usr/bin/env python3
# =============================================================================
# simshim.py - drop-in vlib / vlog / vsim for coverage runs and for VCS
#
# Every simulation flow in this repository calls the QuestaSim commands vlib, vlog
# and vsim (Makefiles, python runners, run_regression.sh). This shim stands in for
# them, so one switch changes every flow without editing each compile line:
#
#   SIM=questa COV=0   pass-through to the real Questa tools (no change at all)
#   SIM=questa COV=1   Questa with code coverage on the RTL only, the functional
#                      coverage models bound in, one UCDB saved per simulation
#   SIM=vcs    COV=0   the same flows on VCS (vlog calls are recorded, vsim
#                      compiles + elaborates once with vcs, then runs simv)
#   SIM=vcs    COV=1   VCS with -cm coverage on the RTL only, the functional
#                      coverage models bound in, one test per simulation in a .vdb
#
# The Makefiles pick the shim up through scripts/sim.mk; the python runners through
# SIM_SHIM_DIR; anything else through PATH (scripts/simshim/env.sh).
#
# Environment
#   SIM        questa | vcs                       (default questa)
#   COV        0 | 1                              (default 0)
#   COV_DIR    where coverage databases go        (default <repo>/coverage_db)
#   COV_TAG    label of the flow in database names (default: directory under the repo)
#   COV_TEST   label of the test                   (default: top + key plusargs)
#   QUESTA_BIN directory of the real vlib/vlog/vsim (default: PATH without this
#              directory, then /cad/mentor/questa_sim-2023.4_5/questasim/bin)
#   VCS_UVM    UVM version passed to -ntb_opts     (default uvm-1.2)
#   FCOV_FINDINGS_FATAL=1  compile the models with +define+FCOV_FINDINGS_FATAL (checks of
#              the open design findings become errors instead of one warning each)
#   SIMSHIM_VERBOSE=1  print the commands the shim runs
#
# Coverage scope (code coverage): the files under source/components, source/main
# (not source/main/ahb_ram.v, a testbench memory model), source/uncore and
# source/debugger (not source/debugger/tb). Everything else (testbenches, VIPs,
# coverage models, and rconvcotm/ accelerator RTL) is compiled without code coverage.
#
# Functional coverage models: coverage/fcov/<ip>_cov.sv. A model is compiled and its
# bind module added as an extra top only when the RTL file it binds to is compiled
# (table COV_MODELS), so unit benches that compile a single module are unaffected.
# =============================================================================
import hashlib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time

SHIM_DIR = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(SHIM_DIR, "..", "..", ".."))
FCOV_DIR = os.path.join(REPO, "rtl_verification", "coverage", "fcov")

SIM = os.environ.get("SIM", "questa").strip().lower() or "questa"
COV = os.environ.get("COV", "0").strip() == "1"
COV_DIR = os.path.abspath(os.environ.get("COV_DIR", os.path.join(REPO, "rtl_verification", "coverage_db")))
VERBOSE = os.environ.get("SIMSHIM_VERBOSE", "0") == "1"
VCS_UVM = os.environ.get("VCS_UVM", "uvm-1.2")
FCOV_DEFS = ["+define+FCOV_FINDINGS_FATAL"] if os.environ.get("FCOV_FINDINGS_FATAL", "0") == "1" else []

# RTL roots for code coverage (paths relative to the repository)
RTL_ROOTS = ["source/components", "source/main", "source/uncore", "source/debugger"]
RTL_EXCLUDE = ["source/main/ahb_ram.v", "source/debugger/tb", "rconvcotm"]

# RTL file (basename) -> (functional coverage file, bind module that is added as a top)
COV_MODELS = {
    "datapath.v":              ("core_cov.sv",       "cov_bind_core"),
    "uncore.sv":               ("uncore_cov.sv",     "cov_bind_uncore"),
    "riscv_soc_ahb.v":         ("soc_cov.sv",        "cov_bind_soc"),
    "uartPC16550D.sv":         ("uart_cov.sv",       "cov_bind_uart"),
    "spi_apb.sv":              ("spi_cov.sv",        "cov_bind_spi"),
    "gpio_apb.sv":             ("gpio_cov.sv",       "cov_bind_gpio"),
    "plic_apb.sv":             ("plic_cov.sv",       "cov_bind_plic"),
    "clint_apb.sv":            ("clint_cov.sv",      "cov_bind_clint"),
    "sysctrl_apb.sv":          ("sysctrl_cov.sv",    "cov_bind_sysctrl"),
    "ahbapbbridge.sv":         ("apb_bridge_cov.sv", "cov_bind_apb_bridge"),
    "core_step_controller.sv": ("dbg_step_cov.sv",   "cov_bind_dbg_step"),
    "ahb_mux.sv":              ("ahb_mux_cov.sv",    "cov_bind_ahb_mux"),
    "socdebug_adp_control.v":  ("adp_cov.sv",        "cov_bind_adp"),
    "core_debug_ahb.v":        ("coredbg_cov.sv",    "cov_bind_coredbg"),
    "socdebug_uart.v":         ("dbg_uart_cov.sv",   "cov_bind_dbg_uart"),
    "socdebug_ft1248_control.v": ("ft1248_cov.sv",   "cov_bind_ft1248"),
}

HDL_EXT = (".v", ".sv", ".vh", ".svh", ".vp", ".svp", ".vlib")
HEADER_EXT = (".vh", ".svh")

# Questa options that take a value (vlog / vsim)
VLOG_VALUE_OPTS = {"-work", "-timescale", "-suppress", "-L", "-Lf", "-l", "-error", "-warning",
                   "-note", "-msglimit", "-modelsimini", "-y", "-v", "-pslfile", "-ccflags",
                   "-dpiheader", "-sv_seed", "-printinfilenames", "-outf", "-cuname"}
VSIM_VALUE_OPTS = {"-do", "-lib", "-l", "-logfile", "-wlf", "-sv_seed", "-suppress", "-t", "-L",
                   "-Lf", "-sv_lib", "-sv_root", "-modelsimini", "-gblso", "-voptargs", "-qwavedb",
                   "-msgmode", "-displaymsgmode", "-onfinish", "-error", "-warning", "-note",
                   "-fatal", "-title", "-vopt", "-wlfslim", "-coverstore", "-testname"}


def log(msg):
    if VERBOSE:
        sys.stderr.write("[simshim] " + msg + "\n")


def die(msg, code=2):
    sys.stderr.write("[simshim] ERROR: " + msg + "\n")
    sys.exit(code)


# -----------------------------------------------------------------------------
# helpers
# -----------------------------------------------------------------------------
def real_questa(tool):
    """Path of the real Questa tool (never this shim)."""
    cand = []
    qb = os.environ.get("QUESTA_BIN", "")
    if qb:
        cand.append(os.path.join(qb, tool))
    for d in os.environ.get("PATH", "").split(os.pathsep):
        if not d or os.path.abspath(d) == SHIM_DIR:
            continue
        cand.append(os.path.join(d, tool))
    cand += ["/cad/mentor/questa_sim-2023.4_5/questasim/bin/" + tool,
             "/cad/mentor/questa_sim-2023.4_5/bin/" + tool]
    for c in cand:
        if os.path.isfile(c) and os.access(c, os.X_OK) and \
                os.path.dirname(os.path.abspath(c)) != SHIM_DIR:
            return c
    die("real Questa '%s' not found (set QUESTA_BIN or module load questasim)" % tool)


def run(cmd, cwd=None):
    log("run: " + " ".join(shlex.quote(c) for c in cmd))
    sys.stdout.flush()
    return subprocess.call(cmd, cwd=cwd)


def exec_real(tool, args):
    exe = real_questa(tool)
    log("exec: %s %s" % (exe, " ".join(shlex.quote(a) for a in args)))
    sys.stdout.flush()
    os.execv(exe, [exe] + args)


def is_rtl(path):
    rel = os.path.relpath(os.path.realpath(path), os.path.realpath(REPO))
    if rel.startswith(".."):
        return False
    for ex in RTL_EXCLUDE:
        if rel == ex or rel.startswith(ex + "/"):
            return False
    return any(rel == r or rel.startswith(r + "/") for r in RTL_ROOTS)


def read_arg_file(path, rel_to_file):
    """Tokens of a -f / -F file (comments // and # removed)."""
    try:
        with open(path) as fh:
            text = fh.read()
    except OSError:
        die("cannot read argument file %s" % path)
    text = re.sub(r"//[^\n]*", "", text)
    text = re.sub(r"(^|\s)#[^\n]*", r"\1", text)
    toks = shlex.split(text)
    if rel_to_file:
        base = os.path.dirname(os.path.abspath(path))
        out = []
        for t in toks:
            if t.startswith("+incdir+"):
                dirs = t[len("+incdir+"):].split("+")
                out.append("+incdir+" + "+".join(d if os.path.isabs(d) else os.path.join(base, d) for d in dirs if d))
            elif not t.startswith(("-", "+")) and not os.path.isabs(t):
                out.append(os.path.join(base, t))
            else:
                out.append(t)
        return out
    return toks


def expand_args(args):
    """Inline -f / -F files (recursively)."""
    out = []
    i = 0
    while i < len(args):
        a = args[i]
        if a in ("-f", "-F") and i + 1 < len(args):
            out += expand_args(read_arg_file(args[i + 1], a == "-F"))
            i += 2
            continue
        out.append(a)
        i += 1
    return out


def split_vlog(args):
    """-> (options list, files list, work lib). Option values stay attached to their option."""
    opts, files, work = [], [], "work"
    i = 0
    while i < len(args):
        a = args[i]
        if a in VLOG_VALUE_OPTS and i + 1 < len(args):
            if a == "-work":
                work = args[i + 1]
            opts += [a, args[i + 1]]
            i += 2
            continue
        if a.startswith(("-", "+")):
            opts.append(a)
        elif a.lower().endswith(HDL_EXT) or os.path.isfile(a):
            files.append(a)
        else:
            opts.append(a)
        i += 1
    return opts, files, work


def module_names(path):
    """Module / interface names defined in an HDL file (for the VCS -cm_hier file)."""
    try:
        with open(path, errors="replace") as fh:
            text = fh.read()
    except OSError:
        return []
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    return re.findall(r"^\s*(?:module|macromodule)\s+(?:automatic\s+|static\s+)?([A-Za-z_]\w*)", text, flags=re.M)


def uses_uvm(paths):
    for p in paths:
        try:
            with open(p, errors="replace") as fh:
                if re.search(r"uvm_pkg|uvm_macros\.svh", fh.read()):
                    return True
        except OSError:
            pass
    return False


def models_for(files):
    """Functional coverage models (file, bind top) for the RTL files compiled."""
    seen, out = set(), []
    for f in files:
        b = os.path.basename(f)
        if b in COV_MODELS and is_rtl(f) and b not in seen:
            seen.add(b)
            cf, top = COV_MODELS[b]
            path = os.path.join(FCOV_DIR, cf)
            if not os.path.isfile(path):
                die("coverage model %s missing" % path)
            out.append((path, top))
    return out


def state_path(libdir):
    return os.path.join(libdir, ".simshim.json")


def load_state(libdir):
    try:
        with open(state_path(libdir)) as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return {"units": [], "binds": [], "covfiles": [], "rtl": [], "uvm": False, "elab": {}}


def save_state(libdir, st):
    os.makedirs(libdir, exist_ok=True)
    with open(state_path(libdir), "w") as fh:
        json.dump(st, fh, indent=1)


def flow_tag():
    t = os.environ.get("COV_TAG", "")
    if not t:
        rel = os.path.relpath(os.getcwd(), REPO)
        t = "ext" if rel.startswith("..") else rel
    return re.sub(r"[^A-Za-z0-9_.-]+", "_", t.replace("/", ".")).strip("._") or "top"


def test_label(top, plus, seed):
    t = os.environ.get("COV_TEST", "")
    if not t:
        parts = [top]
        keys = ("UVM_TESTNAME", "INSTR_MEM", "HEX", "STREAM", "SEED", "AHB_WAIT_SEED",
                "EXT_STALL_PCT", "WAITS", "STALL_PCT")
        for p in plus:
            m = re.match(r"\+([A-Za-z_][A-Za-z0-9_]*)(?:=(.*))?$", p)
            if m and m.group(1) in keys and m.group(2):
                parts.append(os.path.splitext(os.path.basename(m.group(2)))[0])
            elif m and m.group(1) in ("AHB_WAIT_RANDOM", "BOOT_EXT_ROM"):
                parts.append(m.group(1).lower())
        if seed:
            parts.append("seed" + seed)
        t = "_".join(parts)
    t = re.sub(r"[^A-Za-z0-9_.-]+", "_", t)[:90]
    return "%s__%s__%s_%d" % (flow_tag(), t, time.strftime("%Y%m%d_%H%M%S"), os.getpid())


# -----------------------------------------------------------------------------
# vlib
# -----------------------------------------------------------------------------
def do_vlib(args):
    libs = [a for a in args if not a.startswith("-")]
    if SIM == "questa":
        if COV:
            for l in libs:
                if os.path.isfile(state_path(l)):
                    os.remove(state_path(l))
        exec_real("vlib", args)
    # VCS: a library is a directory that holds the recorded compile units
    for l in libs or ["work"]:
        os.makedirs(l, exist_ok=True)
        save_state(l, {"units": [], "binds": [], "covfiles": [], "rtl": [], "uvm": False, "elab": {}})
    return 0


# -----------------------------------------------------------------------------
# vlog
# -----------------------------------------------------------------------------
def do_vlog(args):
    if SIM == "questa" and not COV:
        exec_real("vlog", args)
    args = expand_args(args)
    opts, files, work = split_vlog(args)
    headers = [f for f in files if f.lower().endswith(HEADER_EXT)]
    rtl = [f for f in files if is_rtl(f) and f not in headers]
    tb = [f for f in files if f not in rtl and f not in headers]
    models = models_for(files) if COV else []

    if SIM == "questa":
        st = load_state(work)
        rc = 0
        ts = []
        if "-timescale" in opts:
            k = opts.index("-timescale")
            ts = ["-timescale", opts[k + 1]]
        # Canonicalize paths so Questa merges all benches' coverage per DU into one file entry
        headers_q = [os.path.realpath(f) for f in headers]
        rtl_q = [os.path.realpath(f) for f in rtl]
        if rtl_q:
            rc = run([real_questa("vlog")] + opts + ["+cover=bcestf"] + headers_q + rtl_q)
            if rc:
                return rc
        if tb:
            rc = run([real_questa("vlog")] + opts + headers_q + tb)
            if rc:
                return rc
        if not rtl_q and not tb and headers_q:
            rc = run([real_questa("vlog")] + opts + headers_q)
            if rc:
                return rc
        new = [m for m in models if m[1] not in st["binds"]]
        if new:
            # cov_pkg is compiled once per library: recompiling it later would make the
            # models compiled before it stale (Questa refuses to load them)
            pkg = [] if st.get("pkg") else [os.path.join(FCOV_DIR, "cov_pkg.sv")]
            rc = run([real_questa("vlog"), "-sv", "-work", work] + (ts or ["-timescale", "1ns/1ps"]) +
                     ["+incdir+" + FCOV_DIR] + FCOV_DEFS + pkg + [m[0] for m in new])
            if rc:
                return rc
            st["pkg"] = True
            st["binds"] += [m[1] for m in new]
        st["rtl"] = sorted(set(st["rtl"]) | set(os.path.abspath(f) for f in rtl))
        save_state(work, st)
        return 0

    # ---- VCS: record the compile unit; vsim compiles and elaborates ----------
    st = load_state(work)
    tr = []          # translated options
    i = 0
    while i < len(opts):
        a = opts[i]
        if a in VLOG_VALUE_OPTS:
            v = opts[i + 1]
            if a == "-timescale":
                tr.append("-timescale=" + v)
            elif a in ("-y", "-v"):
                tr += [a, os.path.abspath(v)]
            i += 2
            continue
        if a.startswith("+incdir+"):
            dirs = [d for d in a[len("+incdir+"):].split("+") if d]
            tr.append("+incdir+" + "+".join(os.path.abspath(d) for d in dirs))
        elif a.startswith("+define+") or a.startswith("+libext+"):
            tr.append(a)
        elif a in ("-sv", "-sv09compat", "-mfcu", "-sfcu", "-incr", "-lint", "-quiet", "-nologo",
                   "-novopt", "-noincr", "-pedanticerrors", "-hazards") or \
                a.startswith(("+acc", "+cover", "-suppress", "+nowarn", "-timescale=")):
            if a.startswith("-timescale="):
                tr.append(a)
        elif a.startswith("-") or a.startswith("+"):
            sys.stderr.write("[simshim] note: vlog option '%s' not used for VCS\n" % a)
        i += 1
    unit = {"opts": tr, "files": [os.path.abspath(f) for f in headers + rtl + tb]}
    st["units"].append(unit)
    if uses_uvm(unit["files"]):
        st["uvm"] = True
    for m in models:
        if m[1] not in st["binds"]:
            st["binds"].append(m[1])
            st["covfiles"].append(m[0])
    st["rtl"] = sorted(set(st["rtl"]) | set(os.path.abspath(f) for f in rtl))
    save_state(work, st)
    for f in unit["files"]:
        if not os.path.isfile(f):
            die("vlog: file not found: %s" % f)
    return 0


# -----------------------------------------------------------------------------
# vsim
# -----------------------------------------------------------------------------
def parse_vsim(args):
    p = {"tops": [], "lib": None, "do": None, "plus": [], "generics": [], "seed": None,
         "log": None, "rest": []}
    i = 0
    while i < len(args):
        a = args[i]
        if a in VSIM_VALUE_OPTS and i + 1 < len(args):
            v = args[i + 1]
            if a == "-do":
                p["do"] = v
            elif a == "-lib":
                p["lib"] = v
            elif a == "-sv_seed":
                p["seed"] = v
            elif a in ("-l", "-logfile"):
                p["log"] = v
            p["rest"] += [a, v]
            i += 2
            continue
        if a.startswith("+"):
            p["plus"].append(a)
        elif re.match(r"-[gG][A-Za-z_]", a):
            p["generics"].append(a[2:])
            p["rest"].append(a)
        elif a.startswith("-"):
            p["rest"].append(a)
        else:
            p["tops"].append(a)
        i += 1
    return p


def lib_of(p):
    """(library directory, [top module names])"""
    lib = p["lib"] or "work"
    names = []
    for t in p["tops"]:
        if "." in t:
            l, n = t.split(".", 1)
            lib = l
            names.append(n)
        else:
            names.append(t)
    return lib, names


def do_vsim(args):
    if SIM == "questa" and not COV:
        exec_real("vsim", args)
    p = parse_vsim(args)
    lib, tops = lib_of(p)

    if SIM == "questa":
        if not tops:
            exec_real("vsim", args)        # e.g. vsim -c -do "vlib work; quit -f"
        st = load_state(lib)
        os.makedirs(os.path.join(COV_DIR, "questa"), exist_ok=True)
        ucdb = os.path.join(COV_DIR, "questa", test_label(tops[0], p["plus"], p["seed"]) + ".ucdb")
        new = []
        i = 0
        prefix = lib + "." if any("." in t for t in p["tops"]) else ""
        while i < len(args):
            a = args[i]
            if a == "-do" and i + 1 < len(args):
                d = args[i + 1]
                if os.path.isfile(d) and not re.search(r"[;\s]", d):
                    d = "do " + d
                new += ["-do", "coverage save -onexit %s; %s" % (ucdb, d)]
                i += 2
                continue
            new.append(a)
            i += 1
        if p["do"] is None:
            new += ["-do", "coverage save -onexit %s; run -all; quit -f" % ucdb]
        if "-coverage" not in new:
            new.insert(0, "-coverage")
        # A bind whose target module is compiled but not instantiated in this bench (e.g. the
        # coreless UVM bench compiles all of source/ but has no core) is a suppressible vopt
        # error (vopt-10717) in Questa; there is simply nothing to cover, so it is suppressed.
        nosup = "-suppress 10717"
        for k, a in enumerate(new):
            if a.startswith("-voptargs="):
                new[k] = a + " " + nosup
                break
            if a == "-voptargs" and k + 1 < len(new):
                new[k + 1] = new[k + 1] + " " + nosup
                break
        else:
            new.insert(1, "-voptargs=" + nosup)
        new += [prefix + b for b in st["binds"]]
        sys.stdout.write("# [simshim] coverage database: %s\n" % ucdb)
        exec_real("vsim", new)

    # ---- VCS ------------------------------------------------------------------
    if not tops:
        m = re.search(r"\bvlib\s+(\S+)", p["do"] or "")
        if m:
            return do_vlib([m.group(1).rstrip(";")])
        die("vsim: no top given")
    if p["do"]:
        for cmd in [c.strip() for c in p["do"].split(";") if c.strip()]:
            if not re.match(r"^(run(\s+-all)?|quit(\s+-f)?|exit)$", cmd):
                sys.stderr.write("[simshim] note: -do command '%s' ignored for VCS "
                                 "(simv runs to completion)\n" % cmd)
    st = load_state(lib)
    if not st["units"]:
        die("vsim: nothing compiled into library '%s'" % lib)

    # merge the recorded compile units into one vcs command (file order kept)
    opts, files, seen = [], [], set()
    timescale = None
    for u in st["units"]:
        for o in u["opts"]:
            if o.startswith("-timescale="):
                timescale = timescale or o
            elif o not in opts:
                opts.append(o)
        for f in u["files"]:
            if f not in seen:
                seen.add(f)
                files.append(f)
    covfiles = []
    if COV and st["covfiles"]:
        covfiles = [os.path.join(FCOV_DIR, "cov_pkg.sv")] + st["covfiles"]
        opts += ["+incdir+" + FCOV_DIR] + FCOV_DEFS
    top = tops[0]
    gen_tag = hashlib.md5(" ".join(sorted(p["generics"])).encode()).hexdigest()[:6] if p["generics"] else "d"
    simv = os.path.abspath(os.path.join(lib, "simv_%s_%s" % (top, gen_tag)))
    cmd = ["vcs", "-full64", "-sverilog", "+v2k", timescale or "-timescale=1ns/1ps",
           "-Mdir=" + os.path.abspath(os.path.join(lib, "csrc_%s_%s" % (top, gen_tag))),
           "-o", simv, "+vcs+lic+wait"]
    if st["uvm"]:
        cmd += ["-ntb_opts", VCS_UVM]
    for g in p["generics"]:
        name, _, val = g.partition("=")
        cmd.append("-pvalue+%s.%s=%s" % (top, name, val))
    for t in tops:
        cmd += ["-top", t]
    if COV:
        for b in st["binds"]:
            cmd += ["-top", b]
    cmd += opts + files + covfiles
    elab_key = hashlib.md5(json.dumps([cmd, COV]).encode()).hexdigest()
    ekey = "%s_%s" % (top, gen_tag)
    vdb = None
    rec = st["elab"].get(ekey)
    if rec and rec.get("key") == elab_key and os.path.isfile(simv):
        vdb = rec.get("vdb")
        log("reusing %s" % simv)
    else:
        if COV:
            os.makedirs(os.path.join(COV_DIR, "vcs"), exist_ok=True)
            vdb = os.path.join(COV_DIR, "vcs", "%s__%s__%s_%d.vdb" %
                               (flow_tag(), top, time.strftime("%Y%m%d_%H%M%S"), os.getpid()))
            hier = os.path.abspath(os.path.join(lib, "cm_hier_%s.cfg" % ekey))
            mods = []
            for f in st["rtl"]:
                for mname in module_names(f):
                    if mname not in mods:
                        mods.append(mname)
            with open(hier, "w") as fh:
                fh.write("// generated by simshim: code coverage on the RTL modules only\n")
                for mname in mods:
                    fh.write("+module %s\n" % mname)
            cmd += ["-cm", "line+cond+tgl+fsm+branch+assert", "-cm_tgl", "mda",
                    "-cm_hier", hier, "-cm_dir", vdb]
        elog = os.path.abspath(os.path.join(lib, "vcs_elab_%s.log" % ekey))
        cmd += ["-l", elog]
        sys.stdout.write("# [simshim] vcs compile+elaborate: %s\n" % elog)
        rc = run(cmd)
        if rc:
            try:
                with open(elog, errors="replace") as fh:
                    sys.stdout.write(fh.read()[-6000:])
            except OSError:
                pass
            sys.stdout.write("** Error: [simshim] vcs elaboration failed (rc=%d)\n" % rc)
            return rc
        st["elab"][ekey] = {"key": elab_key, "vdb": vdb}
        save_state(lib, st)

    rcmd = [simv] + p["plus"]
    if p["seed"]:
        rcmd.append("+ntb_random_seed_automatic" if p["seed"] == "random" else "+ntb_random_seed=" + p["seed"])
    if COV and vdb:
        name = test_label(top, p["plus"], p["seed"])
        rcmd += ["-cm", "line+cond+tgl+fsm+branch+assert", "-cm_dir", vdb, "-cm_name", name]
        sys.stdout.write("# [simshim] coverage database: %s (test %s)\n" % (vdb, name))
    if p["log"]:
        rcmd += ["-l", p["log"]]
    return run(rcmd)


def main():
    tool = os.path.basename(sys.argv[0])
    args = sys.argv[1:]
    if tool == "simshim.py" and args:
        tool, args = args[0], args[1:]
    if SIM not in ("questa", "vcs"):
        die("SIM must be questa or vcs (got '%s')" % SIM)
    if tool == "vlib":
        return do_vlib(args)
    if tool == "vlog":
        return do_vlog(args)
    if tool == "vsim":
        return do_vsim(args)
    if tool == "vmap":
        return 0 if SIM == "vcs" else exec_real("vmap", args)
    die("unknown tool '%s'" % tool)


if __name__ == "__main__":
    sys.exit(main())
