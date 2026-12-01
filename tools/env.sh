# Shared settings for the shell tools; sourced, not run. Personal values go in local/env.sh
# (git-ignored), for example:
#   SER9_HOST=my-ser9                 # ssh host of the SER9 while it runs Linux (default: ser9)
#   SER9_SUDO_PASSFILE='~/.sudopass'  # optional: password file ON THE SER9 for unattended sudo;
#                                     # without it the tools use plain sudo (NOPASSWD or a prompt)
_env_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck disable=SC1091
[[ -f $_env_root/local/env.sh ]] && . "$_env_root/local/env.sh"
SER9_HOST=${SER9_HOST:-ser9}
# RS: shell text that defines s() (sudo) for commands run on the SER9 over ssh.
RS="PWF=${SER9_SUDO_PASSFILE:-}; s(){ if [ -n \"\$PWF\" ] && [ -s \"\$PWF\" ]; then sudo -S -p '' \"\$@\" < \"\$PWF\"; else sudo \"\$@\"; fi; }"
