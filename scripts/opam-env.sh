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
#
# Also defines ltdb_check_opam_tools, which callers that are about to
# build with dune run to check that dune and grew come from that switch.

_ltdb_opam=""
if [ -x "$HOME/.local/bin/opam" ]; then
  _ltdb_opam="$HOME/.local/bin/opam"
elif command -v opam >/dev/null 2>&1; then
  _ltdb_opam=opam
fi

# bin directory of the switch this script put on PATH (empty when it
# left PATH alone); read by ltdb_check_opam_tools below
_ltdb_switch_bin=""
if [ -n "$_ltdb_opam" ]; then
  _ltdb_switch="${LTDB_OPAM_SWITCH:-grammary}"
  _ltdb_switches=$("$_ltdb_opam" switch list --short 2>/dev/null || true)
  if printf '%s\n' "$_ltdb_switches" | grep -qxF -- "$_ltdb_switch"; then
    eval "$("$_ltdb_opam" env --switch="$_ltdb_switch" --set-switch)"
    _ltdb_switch_bin="${OPAM_SWITCH_PREFIX:+$OPAM_SWITCH_PREFIX/bin}"
  elif ! command -v dune >/dev/null 2>&1 || ! command -v grew >/dev/null 2>&1; then
    eval "$("$_ltdb_opam" env)"
    _ltdb_switch_bin="${OPAM_SWITCH_PREFIX:+$OPAM_SWITCH_PREFIX/bin}"
  fi
  unset _ltdb_switch _ltdb_switches
fi
unset _ltdb_opam

# ltdb_check_opam_tools — check that dune and grew are there and come
# from the switch chosen above.
#
# A switch that has dune but not grew (an install that did not finish)
# lets grew, or the libraries dune links, be found in another switch or
# in the system OCaml; the build then fails with "is not a compiled
# interface for this version of OCaml", which does not say what is
# wrong.  Returns 1 with an explanation on stderr when a tool is missing
# or is not in the chosen switch.  When this script left PATH alone
# (both tools were already there), tools in two different directories
# only get a warning: that may be a deliberate setup.
ltdb_check_opam_tools() {
  local dune_path grew_path tool path switch_name
  # the version constraints are explained under "Install grew" in
  # doc/grew-match.md; keep the two in step
  local packages="dune dream dep2pictlib 'grew>=1.21' 'grewlib>=1.21' 'conll!=1.20.0'"
  local install="opam install $packages"
  dune_path=$(command -v dune 2>/dev/null || true)
  grew_path=$(command -v grew 2>/dev/null || true)

  if [ -n "$_ltdb_switch_bin" ]; then
    switch_name=$(basename "$(dirname "$_ltdb_switch_bin")")
    install="opam install --switch=$switch_name $packages"
    for tool in dune grew; do
      if [ "$tool" = dune ]; then path=$dune_path; else path=$grew_path; fi
      if [ "$path" != "$_ltdb_switch_bin/$tool" ]; then
        echo "$tool is not installed in the opam switch '$switch_name'" \
             "($_ltdb_switch_bin)" >&2
        if [ -n "$path" ]; then
          echo "  (found instead: $path, which belongs to another OCaml)" >&2
        fi
        echo "Install the packages into that switch:" >&2
        echo "  $install" >&2
        echo "See 'Install grew' in doc/grew-match.md" >&2
        return 1
      fi
    done
    return 0
  fi

  if [ -z "$dune_path" ] || [ -z "$grew_path" ]; then
    echo "grew/dune not found; install them with opam:" >&2
    echo "  $install" >&2
    echo "See 'Install grew' in doc/grew-match.md" >&2
    return 1
  fi
  if [ "$(dirname "$dune_path")" != "$(dirname "$grew_path")" ]; then
    echo "Warning: dune and grew are in different directories:" >&2
    echo "  $dune_path" >&2
    echo "  $grew_path" >&2
    echo "If the build fails with errors about a different version of" >&2
    echo "OCaml, see 'Stale opam switch' in doc/grew-match.md" >&2
  fi
  return 0
}
