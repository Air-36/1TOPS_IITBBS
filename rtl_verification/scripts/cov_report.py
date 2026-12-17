#!/usr/bin/env python3
# =============================================================================
# cov_report.py - merge the coverage databases of a coverage regression and report them
#                 per sign-off checklist item (4.9, 4.14, 5.8, 5.9, 6.3, 6.15, 6.16)
#
#   python3 scripts/cov_report.py [--sim questa|vcs] [--cov-dir DIR] [--out DIR]
#   (make cov_report from the repository root)
#
# Input : COV_DIR/questa/*.ucdb  (SIM=questa COV=1 runs)   or
#         COV_DIR/vcs/*.vdb      (SIM=vcs    COV=1 runs)
# Output: OUT (default COV_DIR/report_<sim>/):
#         merged database, full text reports, HTML, per-scope code coverage tables and
#         coverage_summary.md (one line per checklist item, with the goal and PASS / OPEN).
#
# Code-coverage scopes are the RTL file lists below. Exclusions are applied only from
# coverage/exclusions/ (each one needs a waiver in coverage_impl.md section 6); nothing
# is excluded by default.
# =============================================================================
import argparse
import glob
import os
import re
import subprocess
import sys
import time

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
EXCL_DIR = os.path.join(REPO, "rtl_verification", "coverage", "exclusions")
EXCL_ACCEL_ROOT = "rconvcotm"


def modules_in(globs_):
    mods = []
    for g in globs_:
        if g.startswith(EXCL_ACCEL_ROOT + "/"):
            continue
        for f in sorted(glob.glob(os.path.join(REPO, g))):
            rel = os.path.relpath(os.path.realpath(f), os.path.realpath(REPO))
            if rel == EXCL_ACCEL_ROOT or rel.startswith(EXCL_ACCEL_ROOT + "/"):
                continue
            try:
                txt = open(f, errors="replace").read()
            except OSError:
                continue
            txt = re.sub(r"/\*.*?\*/", "", txt, flags=re.S)
            txt = re.sub(r"//[^\n]*", "", txt)
            for m in re.findall(r"^\s*module\s+([A-Za-z_]\w*)", txt, flags=re.M):
                if m not in mods:
                    mods.append(m)
    return mods


# scope name -> (checklist item, RTL files, goal %)
SCOPES = {
    "core": ("5.9", ["source/components/*.v", "source/main/riscv_cpu.v"], 95.0),
    "soc":  ("6.16", ["source/uncore/*.sv", "source/main/soc/*.v", "source/debugger/*.v",
                      "source/debugger/*.sv"], 95.0),
    "unit": ("4.9", ["source/components/alu.v", "source/components/branching_unit.v",
                     "source/components/controller.v", "source/components/main_decoder.v",
                     "source/components/alu_decoder.v", "source/components/priv_decoder.v",
                     "source/components/hazard.v", "source/components/reg_file.v",
                     "source/components/imm_extend.v", "source/components/subword_unit.v",
                     "source/components/csr_file.v", "source/components/trap_unit.v",
                     "source/components/ahbinterface.v", "source/components/ebu.v",
                     "source/components/pl_reg_*.v"], None),
}

# functional coverage groups -> checklist item (matched on the covergroup type name)
# Covergroup names are normalised to "<collector>/<covergroup>": the bound models appear as
# u_<model>/<cg> (Questa: instance name) or <model>/<cg> (urg: module name); UVM collectors
# as <class>/<cg>. The patterns are anchored so that e.g. uncore_cov never matches core_cov.
FCOV_ITEMS = [
    ("4.14", "base-ISA opcodes, load/store sizes", [r"^(u_)?core_cov/cg_(retire|ldst)$"], 100.0),
    ("5.8",  "instruction, hazard, trap, CSR, bus delay buckets", [r"^(u_)?core_cov/"], 100.0),
    ("6.3",  "register fields and peripheral modes",
     [r"^soc_reg_field_cov/", r"^(u_)?(uart|spi|gpio|plic|clint|sysctrl)_cov/"], 100.0),
    ("6.15", "address map, interrupt sources, boot paths",
     [r"^(u_)?(uncore|soc|apb_bridge)_cov/", r"^soc_(full_)?coverage/"], 100.0),
    ("dbg",  "debugger (ADP, step controller, bus mux, debug registers, UART / FT1248 links)",
     [r"^(u_)?(adp|dbg_step|ahb_mux|coredbg|dbg_uart|ft1248)_cov/"], 100.0),
    ("4.x",  "unit benches (ALU, branch, immediates, subword, register file, decoders, hazard, CSR, "
             "trap, pipeline registers, AHB interface, IFU/LSU/EBU cluster)",
     [r"^(alu|branch|imm|subword|regfile|controller|hazard|csr|trap|plregs)_coverage/",
      r"^(ifu_client|lsu_client|ebu_monitor)/"], 100.0),
    ("core", "core environment (resets, debugger freezes, interrupt requests, bus transfers)",
     [r"^core_env_coverage/"], 100.0),
]


def cg_key(path):
    """'/tb_core_arch/dut/dp/u_core_cov/cg_retire' or 'core_cov::cg_retire' -> collector/cg"""
    parts = [x for x in re.split(r"/|::", path) if x]
    return "/".join(parts[-2:]) if len(parts) >= 2 else path

CODE_METRICS = ["Statements", "Branches", "Toggles", "Conditions", "Expressions", "FSM States", "FSM Transitions"]


def sh(cmd, log, cwd=None):
    with open(log, "a") as fh:
        fh.write("\n$ " + " ".join(cmd) + "\n")
        fh.flush()
        rc = subprocess.call(cmd, stdout=fh, stderr=subprocess.STDOUT, cwd=cwd)
        fh.write("[rc=%d]\n" % rc)
    return rc


def try_cmds(variants, log, cwd=None):
    """Run the first variant that succeeds (tool versions differ in option spelling)."""
    for v in variants:
        if sh(v, log, cwd) == 0:
            return True
    return False


# -----------------------------------------------------------------------------
# Questa
# -----------------------------------------------------------------------------
def questa(cov_dir, out, log):
    ucdbs = sorted(glob.glob(os.path.join(cov_dir, "questa", "*.ucdb")))
    if not ucdbs:
        print("no UCDB files in %s/questa (run with SIM=questa COV=1 first)" % cov_dir)
        return None
    groups = {"all": ucdbs, "unit": [u for u in ucdbs if "unit_verification" in os.path.basename(u)]}
    merged = {}
    for g, files in groups.items():
        if not files:
            continue
        m = os.path.join(out, "merged_%s.ucdb" % g)
        lst = os.path.join(out, "inputs_%s.txt" % g)
        with open(lst, "w") as fh:
            fh.write("\n".join(files) + "\n")
        if not try_cmds([["vcover", "merge", "-inputs", lst, "-out", m],
                         ["vcover", "merge", m] + files], log):
            print("vcover merge failed for %s (see %s)" % (g, log))
            return None
        # exclusions (waivers) -> a separate, excluded database
        excl = os.path.join(EXCL_DIR, "questa_exclusions.do")
        if has_active(excl, "#"):
            me = m.replace(".ucdb", "_excl.ucdb")
            sh(["vsim", "-c", "-viewcov", m, "-do", "do %s; coverage save %s; quit -f" % (excl, me)], log)
            if os.path.isfile(me):
                m = me
        merged[g] = m
    m_all = merged["all"]
    sh(["vcover", "report", "-summary", "-output", os.path.join(out, "summary.txt"), m_all], log)
    try_cmds([["vcover", "report", "-details", "-code", "bcefst", "-bydu", "-output",
               os.path.join(out, "code_bydu.txt"), m_all],
              ["vcover", "report", "-code", "bcefst", "-bydu", "-output", os.path.join(out, "code_bydu.txt"), m_all]],
             log)
    if "unit" in merged:
        try_cmds([["vcover", "report", "-code", "bcefst", "-bydu", "-output",
                   os.path.join(out, "code_bydu_unit.txt"), merged["unit"]]], log)
    try_cmds([["vcover", "report", "-cvg", "-details", "-output", os.path.join(out, "functional.txt"), m_all]], log)
    try_cmds([["vcover", "report", "-html", "-output", os.path.join(out, "html"), "-details", m_all],
              ["vcover", "report", "-html", "-htmldir", os.path.join(out, "html"), m_all]], log)
    res = {"code": {}, "fcov": {}, "tests": len(ucdbs)}
    for scope, (_, files, _) in SCOPES.items():
        rpt = os.path.join(out, "code_bydu_unit.txt" if scope == "unit" else "code_bydu.txt")
        res["code"][scope] = questa_scope(rpt, modules_in(files))
    res["fcov"] = questa_fcov(os.path.join(out, "functional.txt"), os.path.join(out, "functional_holes.txt"))
    return res


def questa_scope(rpt, mods):
    """Sum bins / hits per metric over the design units of a scope."""
    tot = {}
    per_du = {}
    try:
        text = open(rpt, errors="replace").read()
    except OSError:
        return {"error": "report %s missing" % rpt}
    cur = None
    for line in text.splitlines():
        m = re.search(r"Design Unit:\s*(\S+)", line)
        if m:
            name = m.group(1).split(".")[-1].split("(")[0]
            cur = name if name in mods else None
            continue
        if cur is None:
            continue
        m = re.match(r"\s*(Statements|Branches|Toggle Bins|Toggles|Conditions|Expressions|FSM States|FSM Transitions)"
                     r"\s+(\d+)\s+(\d+)\s+(\d+)", line)
        if m:
            metric = "Toggles" if m.group(1).startswith("Toggle") else m.group(1)
            bins, hits = int(m.group(2)), int(m.group(3))
            per_du.setdefault(cur, {})[metric] = (bins, hits)
    for du, d in per_du.items():
        for k, (b, h) in d.items():
            tb, th = tot.get(k, (0, 0))
            tot[k] = (tb + b, th + h)
    return {"total": tot, "per_du": per_du, "missing": [m for m in mods if m not in per_du]}


def questa_fcov(rpt, holes_path=None):
    """Parse functional.txt, merge *_cov covergroups across benches, and write holes report."""
    out = {}
    try:
        lines = open(rpt, errors="replace").read().splitlines()
    except OSError:
        return out
    from collections import defaultdict
    # Merge bins across all instances sharing (du, cg_short) so each covergroup reports
    # its true merged coverage across all runs; package covergroups keep collector/cg.
    cp_total = defaultdict(lambda: defaultdict(int))
    cp_all = defaultdict(lambda: defaultdict(set))
    cp_covered = defaultdict(lambda: defaultdict(set))
    du = None
    k = None
    cp = None
    i = 0
    n = len(lines)
    while i < n:
        line = lines[i]
        if line.startswith("COVERGROUP COVERAGE:"):
            break
        m = re.match(r"^=== Design Unit:\s*(\S+)", line)
        if m:
            du = m.group(1).split(".")[-1]
            k = None
            cp = None
            i += 1
            continue
        m = re.match(r"^\s*TYPE\s+(\S+)", line)
        if m and du:
            full_tp = m.group(1)
            cg_short = full_tp.split("/")[-1]
            k = cg_key(full_tp) if du.endswith("_pkg") else ("%s/%s" % (du, cg_short))
            cp = None
            i += 1
            continue
        if k:
            m = re.match(r"^\s*(Coverpoint|Cross)\s+(\S+)", line)
            if m:
                cp = m.group(2)
                for j in range(i + 1, min(i + 5, n)):
                    m2 = re.match(r"^\s*covered/total bins:\s+(\d+)\s+(\d+)", lines[j])
                    if m2:
                        cp_total[k][cp] = int(m2.group(2))
                        break
                i += 1
                continue
            if re.match(r"^\s+bin\s+", line) and cp:
                combined = line
                if not re.search(r"(Covered|ZERO|Uncovered)\s*$", combined) and i + 1 < n and \
                        re.match(r"^\s+\d+\s+", lines[i + 1]):
                    combined = combined.rstrip() + " " + lines[i + 1].strip()
                    i += 1
                m = re.match(r"^\s+bin\s+(.+?)\s+(\d+)\s+(?:\d+|-)\s+(?:-|[\d.]+)\s+(Covered|ZERO|Uncovered)\s*$",
                             combined)
                if m:
                    bname, hits, st = m.groups()
                    bname = bname.strip()
                    cp_all[k][cp].add(bname)
                    if st == "Covered" or int(hits) > 0:
                        cp_covered[k][cp].add(bname)
        i += 1
    holes = []
    for k, cps in sorted(cp_total.items()):
        tot = sum(cps.values())
        hit = sum(len(cp_covered[k][c]) for c in cps)
        cp_pcts = [100.0 * len(cp_covered[k][c]) / cps[c] for c in cps if cps[c]]
        if tot:
            cov_pct = (sum(cp_pcts) / len(cp_pcts)) if cp_pcts else (100.0 * hit / tot)
            out[k] = (cov_pct, hit, tot)
        if hit < tot:
            holes.append("=== %s (%d / %d) ===" % (k, hit, tot))
            for c, ctot in cps.items():
                chit = len(cp_covered[k][c])
                if chit < ctot:
                    miss = sorted(cp_all[k][c] - cp_covered[k][c])
                    preview = ", ".join(miss[:25]) + (" (+%d more)" % (len(miss) - 25) if len(miss) > 25 else "")
                    holes.append("  %-24s %3d / %3d | missing: %s" % (c, chit, ctot, preview or "(unknown)"))
    if holes_path:
        with open(holes_path, "w") as fh:
            fh.write("\n".join(holes) + ("\n" if holes else ""))
    return out


# -----------------------------------------------------------------------------
# VCS / urg
# -----------------------------------------------------------------------------
def vcs(cov_dir, out, log):
    vdbs = sorted(glob.glob(os.path.join(cov_dir, "vcs", "*.vdb")))
    if not vdbs:
        print("no .vdb in %s/vcs (run with SIM=vcs COV=1 first)" % cov_dir)
        return None
    excl = os.path.join(EXCL_DIR, "vcs_exclusions.el")
    el = ["-elfile", excl] if has_active(excl, "//") else []
    merged = os.path.join(out, "merged_all")
    lst = os.path.join(out, "inputs_all.txt")
    with open(lst, "w") as fh:
        fh.write("\n".join(vdbs) + "\n")
    if not try_cmds([["urg", "-full64", "-f", lst, "-dbname", merged, "-format", "both",
                      "-report", os.path.join(out, "urg_all")] + el,
                     ["urg", "-full64", "-dir"] + vdbs + ["-dbname", merged, "-format", "both",
                                                          "-report", os.path.join(out, "urg_all")] + el], log):
        print("urg merge failed (see %s)" % log)
        return None
    mdb = merged if merged.endswith(".vdb") else merged + ".vdb"
    if not os.path.isdir(mdb):
        mdb = merged
    res = {"code": {}, "fcov": {}, "tests": len(vdbs)}
    unit_vdbs = [v for v in vdbs if "unit_verification" in os.path.basename(v)]
    for scope, (_, files, _) in SCOPES.items():
        hier = os.path.join(out, "scope_%s.hier" % scope)
        with open(hier, "w") as fh:
            for m in modules_in(files):
                fh.write("+module %s\n" % m)
        src = (["-dir"] + unit_vdbs) if scope == "unit" and unit_vdbs else ["-dir", mdb]
        rdir = os.path.join(out, "urg_%s" % scope)
        sh(["urg", "-full64"] + src + ["-hier", hier, "-format", "text", "-report", rdir] + el, log)
        res["code"][scope] = urg_dashboard(os.path.join(rdir, "dashboard.txt"))
    res["fcov"] = urg_groups(os.path.join(out, "urg_all", "groups.txt"))
    return res


def urg_dashboard(path):
    try:
        lines = open(path, errors="replace").read().splitlines()
    except OSError:
        return {"error": "report %s missing" % path}
    for i, l in enumerate(lines):
        if "Total Module Definition Coverage Summary" in l and i + 2 < len(lines):
            hdr = lines[i + 1].split()
            val = lines[i + 2].split()
            return {"pct": dict(zip(hdr, val))}
    return {"error": "no summary in %s" % path}


def urg_groups(path):
    out = {}
    try:
        lines = open(path, errors="replace").read().splitlines()
    except OSError:
        return out
    for l in lines:
        t = l.split()
        if len(t) > 2 and re.match(r"^\d+(\.\d+)?$", t[0]) and "::" in t[-1]:
            out[cg_key(t[-1])] = (float(t[0]), None, None)
    return out


# -----------------------------------------------------------------------------
def has_active(path, comment):
    try:
        for l in open(path):
            s = l.strip()
            if s and not s.startswith(comment):
                return True
    except OSError:
        pass
    return False


def pct(b, h):
    return 100.0 * h / b if b else None


def summary(sim, res, out):
    L = []
    L.append("# Coverage summary (%s)  %s" % (sim, time.strftime("%Y-%m-%d %H:%M")))
    L.append("")
    L.append("Databases merged: %d. Exclusions: %s." % (
        res["tests"], "applied from coverage/exclusions/" if any(
            has_active(os.path.join(EXCL_DIR, f), c) for f, c in
            (("questa_exclusions.do", "#"), ("vcs_exclusions.el", "//"))) else "none"))
    L.append("")
    L.append("## Code coverage (statement / branch / toggle; goal per checklist)")
    L.append("")
    L.append("| Item | Scope | Statement | Branch | Toggle | Condition | FSM | Goal | Status |")
    L.append("|---|---|---|---|---|---|---|---|---|")
    for scope, (item, _, goal) in SCOPES.items():
        r = res["code"].get(scope, {})
        if "error" in r:
            L.append("| %s | %s | %s | | | | | | OPEN |" % (item, scope, r["error"]))
            continue
        if sim == "questa":
            t = r.get("total", {})
            vals = [pct(*t[k]) if k in t else None for k in ("Statements", "Branches", "Toggles", "Conditions")]
            fsm = t.get("FSM States")
            vals.append(pct(*fsm) if fsm else None)
        else:
            p = r.get("pct", {})
            def f(k):
                try:
                    return float(p.get(k))
                except (TypeError, ValueError):
                    return None
            vals = [f("LINE"), f("BRANCH"), f("TOGGLE"), f("COND"), f("FSM")]
        main3 = [v for v in vals[:3] if v is not None]
        if goal is None:
            status = "REVIEW"
        else:
            status = "PASS" if len(main3) == 3 and min(main3) >= goal else "OPEN"
        L.append("| %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
            item, scope, *[("%.2f %%" % v) if v is not None else "-" for v in vals],
            ("%.0f %%" % goal) if goal else "reviewed", status))
        if sim == "questa" and r.get("missing"):
            L.append("|  |  | not in the databases: %s |  |  |  |  |  |  |" % ", ".join(r["missing"]))
    L.append("")
    L.append("## Functional coverage (union over all benches; goal 100 % or a written waiver)")
    L.append("")
    L.append("Coverage per covergroup = mean of its coverpoints and crosses; bins = covered / total bins.")
    L.append("Missing bins: `functional_holes.txt` (Questa) or the urg report.")
    L.append("")
    fc = res["fcov"]
    for item, what, pats, goal in FCOV_ITEMS:
        hits = [(n, v) for n, v in sorted(fc.items()) if any(re.search(p, n) for p in pats)]
        if not hits:
            L.append("**%s** %s: no data (OPEN)" % (item, what))
            L.append("")
            continue
        avg = sum(v[0] for _, v in hits) / len(hits)
        L.append("**%s** %s: mean %.2f %% over %d covergroups (%s)" % (item, what, avg, len(hits),
                 "PASS" if all(v[0] >= goal for _, v in hits) else "OPEN"))
        L.append("")
        L.append("| Covergroup | Coverage | Bins | Status |")
        L.append("|---|---|---|---|")
        for n, v in hits:
            bins = "%d / %d" % (v[1], v[2]) if v[1] is not None else "-"
            L.append("| `%s` | %.2f %% | %s | %s |" % (n, v[0], bins, "PASS" if v[0] >= goal else "OPEN"))
        L.append("")
    L.append("")
    L.append("Holes: see the detailed reports in this directory; every hole is closed by a test,")
    L.append("fixed in the RTL, or waived in coverage_impl.md section 6 (never by editing the model).")
    path = os.path.join(out, "coverage_summary.md")
    with open(path, "w") as fh:
        fh.write("\n".join(L) + "\n")
    return path


def reparse(sim, out):
    """Summary from the reports already produced in out/ (after a parser change)."""
    res = {"code": {}, "fcov": {}, "tests": len(open(os.path.join(out, "inputs_all.txt")).read().split())
           if os.path.isfile(os.path.join(out, "inputs_all.txt")) else 0}
    for scope, (_, files, _) in SCOPES.items():
        if sim == "questa":
            rpt = os.path.join(out, "code_bydu_unit.txt" if scope == "unit" else "code_bydu.txt")
            res["code"][scope] = questa_scope(rpt, modules_in(files))
        else:
            res["code"][scope] = urg_dashboard(os.path.join(out, "urg_%s" % scope, "dashboard.txt"))
    res["fcov"] = (questa_fcov(os.path.join(out, "functional.txt"), os.path.join(out, "functional_holes.txt"))
                   if sim == "questa" else urg_groups(os.path.join(out, "urg_all", "groups.txt")))
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sim", default=os.environ.get("SIM", "questa"))
    ap.add_argument("--cov-dir", default=os.environ.get("COV_DIR", os.path.join(REPO, "rtl_verification", "coverage_db")))
    ap.add_argument("--out", default=None)
    ap.add_argument("--from-reports", action="store_true",
                    help="re-parse the text reports already in --out (no simulator tools run)")
    a = ap.parse_args()
    out = os.path.abspath(a.out or os.path.join(a.cov_dir, "report_" + a.sim))
    os.makedirs(out, exist_ok=True)
    log = os.path.join(out, "cov_report.log")
    if a.from_reports:
        res = reparse(a.sim, out)
    else:
        open(log, "w").close()
        res = questa(a.cov_dir, out, log) if a.sim == "questa" else vcs(a.cov_dir, out, log)
    if res is None:
        print("coverage report not produced; tool log: %s" % log)
        return 1
    p = summary(a.sim, res, out)
    print(open(p).read())
    print("reports: %s" % out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
