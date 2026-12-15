# source scripts/simshim/env.sh  -  put the vlib/vlog/vsim shim first on PATH for this shell
# (needed only when running a python runner or a script by hand with SIM=vcs or COV=1;
#  the Makefiles and scripts/regress.sh do this themselves)
SIM_SHIM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export SIM_SHIM_DIR
case ":$PATH:" in *":$SIM_SHIM_DIR:"*) ;; *) export PATH="$SIM_SHIM_DIR:$PATH" ;; esac
export SIM="${SIM:-questa}" COV="${COV:-0}"
