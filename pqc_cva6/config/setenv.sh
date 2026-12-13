# Tool environment for the CVA6 cook.py flow (source from the cva6 root).
# Paths are relative to this file; adjust the tool locations to your machine.
CFG=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export CONFIG_DIR=$CFG
export NUM_JOBS=${NUM_JOBS:-12}
export SPIKE_PATH=$CFG/../cva6/tools/spike
export VERILATOR_INSTALL_DIR=${VERILATOR_INSTALL_DIR:-$CFG/../tools/verilator-v5.050}
export PYTHON_PATH=$HOME/.local/bin
export VENV_PATH=$PWD/.venv
export PATH=$VERILATOR_INSTALL_DIR/bin:$PYTHON_PATH:$PATH
if [ -n "$VENV_PATH" ] && [ -f "$VENV_PATH/bin/activate" ]; then . "$VENV_PATH/bin/activate"; fi
