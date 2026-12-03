# opam-env.sh — put the opam switch (grew, dune) on PATH if needed.
#
# Source this from a script whose child processes run grew or dune.
#
# If an opam switch named $LTDB_OPAM_SWITCH (default: grammary) exists,
# it is always used, whatever switch is currently selected and whatever
# dune/grew are already on PATH: a dedicated switch with its own
# compiler is the one set up for this (see doc/grew-match.md), while the
# selected one may be a system-compiler switch that an OS upgrade has
# left stale.  Otherwise the currently selected switch is used, and only
# when dune or grew is missing from PATH.
#
# Quietly does nothing when opam is missing (callers decide whether
# that is fatal).

_ltdb_opam=""
if [ -x "$HOME/.local/bin/opam" ]; then
  _ltdb_opam="$HOME/.local/bin/opam"
elif command -v opam >/dev/null 2>&1; then
  _ltdb_opam=opam
fi

if [ -n "$_ltdb_opam" ]; then
  _ltdb_switch="${LTDB_OPAM_SWITCH:-grammary}"
  _ltdb_switches=$("$_ltdb_opam" switch list --short 2>/dev/null || true)
  if printf '%s\n' "$_ltdb_switches" | grep -qxF -- "$_ltdb_switch"; then
    eval "$("$_ltdb_opam" env --switch="$_ltdb_switch" --set-switch)"
  elif ! command -v dune >/dev/null 2>&1 || ! command -v grew >/dev/null 2>&1; then
    eval "$("$_ltdb_opam" env)"
  fi
  unset _ltdb_switch _ltdb_switches
fi
unset _ltdb_opam
