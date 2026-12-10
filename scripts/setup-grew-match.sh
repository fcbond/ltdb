#!/usr/bin/env bash
# setup-grew-match.sh
#
# Clone and build the grew-match stack (grew_match_quick, the grew_match
# frontend and the patched grew_match_dream backend) next to the LTDB
# app, and optionally precompile a corpora description so that
# `run.sh --grew-match` starts quickly.
#
# Usage: scripts/setup-grew-match.sh [CORPORA_JSON]
#   CORPORA_JSON - corpora description (e.g. web/db/grew_corpora.json);
#                  when given it is installed as the grew corpusbank and
#                  compiled with `grew compile` (a no-op when up to date).
#
# Requires grew and dune from an opam switch (see doc/grew-match.md).

set -euo pipefail

corpora="${1:-}"
# resolve the corpora path relative to the caller's cwd before we cd
if [ -n "$corpora" ]; then
  corpora=$(realpath "$corpora")
fi

cd "$(dirname "$0")/.."

# grew and dune live in the opam switch, which may not be on PATH
source scripts/opam-env.sh
# both must be there, and from the same switch (the function says what
# is wrong and how to fix it)
ltdb_check_opam_tools || exit 1

# Upstream commits the stack is pinned to.  etc/grew_match.patch and
# etc/grew_match_dream.patch are diffs against exactly these commits;
# to move to a newer upstream, rebase the patches and update the pins
# together (see "Updating the pinned commits" in doc/grew-match.md).
GMQ_COMMIT=ee3e866e8883db35701e14256a5d1272d5f8de32
GM_COMMIT=1f57c3526aadbce3ec3d8cdc80e9b3df41e2eb82
GMD_COMMIT=69a2256045856b0d3af9c3213f7ab940d84dcad9

# pinned_checkout DIR URL COMMIT [PATCH]
#
# Make DIR a checkout of URL at COMMIT, with PATCH applied and committed
# on top.  The checkout is left on a detached HEAD on purpose:
# grew_match_quick.py runs `git pull` in the frontend and backend
# clones on every start, and on a branch that would merge new upstream
# commits into our patched tree (or stop half-way on a conflict).  On a
# detached HEAD the pull is refused and the pinned tree stays as it is.
#
# A checkout already at COMMIT with this exact PATCH on top is left
# alone (the patch commit's message records the patch file's checksum,
# so an edited patch is noticed even when the pin has not moved).  Any
# other checkout, e.g. from an older version of this script, is moved
# to the pin.  Uncommitted changes in it (grew_match_quick.py
# rewrites the backend's config.json on every start) are put aside with
# `git stash`, not discarded.
pinned_checkout() {
  local dir=$1 url=$2 commit=$3 patch=${4:-}
  local base previous previous_ref stashed="" patch_sum="" applied_sum=""
  if [ ! -d "$dir/.git" ]; then
    git clone "$url" "$dir"
  fi
  # a checkout made before grew-match moved to GitHub still points at
  # the old Inria server: the pin cannot be fetched from there, and
  # grew_match_quick.py deletes a frontend whose remote mentions inria
  if [ "$(git -C "$dir" remote get-url origin 2>/dev/null)" != "$url" ]; then
    git -C "$dir" remote set-url origin "$url" 2>/dev/null \
        || git -C "$dir" remote add origin "$url"
  fi
  if [ -n "$patch" ]; then
    base=$(git -C "$dir" rev-parse -q --verify 'HEAD^' 2>/dev/null || true)
    patch_sum=$(sha256sum "$patch" | cut -d' ' -f1)
    applied_sum=$(git -C "$dir" log -1 --format=%B 2>/dev/null \
        | sed -n 's/^patch-sha256: //p')
  else
    base=$(git -C "$dir" rev-parse -q --verify HEAD)
  fi
  if [ "$base" = "$commit" ] && [ "$applied_sum" = "$patch_sum" ]; then
    # a patched checkout must also be detached (see above); an
    # unpatched one is fine on a branch, since nothing pulls there
    if [ -z "$patch" ] || ! git -C "$dir" symbolic-ref -q HEAD >/dev/null; then
      return 0
    fi
  fi
  # From here on the checkout is moved.  Fetch first, so that a network
  # failure stops before anything is touched.
  if ! git -C "$dir" cat-file -e "${commit}^{commit}" 2>/dev/null; then
    git -C "$dir" fetch -q origin
  fi
  previous=$(git -C "$dir" rev-parse -q --verify HEAD)
  previous_ref=$(git -C "$dir" symbolic-ref -q --short HEAD || true)
  # keep a ref on the old HEAD: a commit made by hand on a detached HEAD
  # would otherwise be reachable only through the reflog
  git -C "$dir" update-ref "refs/ltdb-backup/${previous:0:12}" "$previous"
  if [ -n "$(git -C "$dir" status --porcelain --untracked-files=no)" ]; then
    echo "Stashing uncommitted changes in $dir (see: git -C $dir stash list)"
    git -C "$dir" \
        -c user.name="ltdb setup-grew-match.sh" -c user.email="ltdb@localhost" \
        stash push -q -m "ltdb setup-grew-match.sh: before pinning to ${commit:0:7}"
    stashed=1
  fi
  echo "Pinning $dir to ${commit:0:7}" \
       "(previous HEAD kept as refs/ltdb-backup/${previous:0:12})"
  # A failure below must not leave the bare upstream tree behind, or the
  # local edits in the stash (the frontend may be being served from this
  # checkout): put the checkout back exactly as it was.
  if ! git -C "$dir" checkout -q --detach "$commit" \
      || { [ -n "$patch" ] && ! git -C "$dir" apply "$patch"; }; then
    echo "Could not move $dir to ${commit:0:7}${patch:+ with $patch};" \
         "restoring ${previous_ref:-${previous:0:7}}" >&2
    if [ -n "$previous_ref" ]; then
      git -C "$dir" checkout -q --force "$previous_ref"
    else
      git -C "$dir" checkout -q --force --detach "$previous"
    fi
    if [ -n "$stashed" ]; then
      git -C "$dir" stash pop -q
    fi
    return 1
  fi
  if [ -n "$patch" ]; then
    git -C "$dir" \
        -c user.name="ltdb setup-grew-match.sh" -c user.email="ltdb@localhost" \
        commit -qa -m "apply ltdb local patches (etc/$(basename "$patch"))" \
        -m "patch-sha256: $patch_sum"
  fi
}

# grew_match_quick itself: nothing pulls in this checkout, so one that
# is at the pin is left exactly as it is, on a branch or with local
# edits; only a checkout at another commit is moved (edits stashed).
pinned_checkout grew_match_quick \
    https://github.com/grew-nlp/grew_match_quick "$GMQ_COMMIT"

# The backend needs changes that are not upstream (url/code passthrough
# for dependency-rendered results, LTDB_BASE_URL expansion, pred as the
# node label — see doc/grew-match.md), so clone it before
# grew_match_quick.py does and apply them.
gmd=grew_match_quick/local_files/grew_match_dream
pinned_checkout "$gmd" \
    https://github.com/grew-nlp/grew_match_dream.git "$GMD_COMMIT" \
    "$PWD/etc/grew_match_dream.patch"

# Build the backend.  This runs every time: dune only rebuilds what
# changed, so it costs about a second when the binary is current, and
# it means a binary left over from another commit (after a pin or patch
# change, or a run interrupted before the build) is never served.
# (Do not delete an old binary to force a rebuild: dune does not notice
# a target removed from _build by hand and then builds nothing.)
if [ ! -x "$gmd/_build/default/src/main.exe" ]; then
  echo "Building the grew_match_dream backend"
fi
if ! (cd "$gmd" && dune build); then
  echo "Building grew_match_dream failed." >&2
  echo "If the errors mention a different version of OCaml, the opam" >&2
  echo "switch is stale: see 'Stale opam switch' in doc/grew-match.md" >&2
  exit 1
fi

if [ -n "$corpora" ]; then
  if [ ! -f "$corpora" ]; then
    echo "No such corpora description: $corpora" >&2
    exit 1
  fi
  # install the corpusbank exactly as grew_match_quick.py would write it,
  # so a later run.sh --grew-match start finds everything compiled
  mkdir -p grew_match_quick/local_files/corpusbank
  cp "$corpora" grew_match_quick/local_files/corpusbank/gmq_corpora.json
  echo "Compiling corpora from ${corpora} (no-op when up to date)"
  grew compile -CORPUSBANK grew_match_quick/local_files/corpusbank
fi

# The frontend comes last, after the backend build and the corpus
# compilation: when this script upgrades an install whose servers are
# still running (run.sh only stops them after setup succeeds), the
# frontend is served straight from its checkout.  Moving it last means
# a failure above leaves the old frontend in place, still matching the
# old backend that is running.
#
# Clone the frontend ourselves: if only local_files/grew_match/instances
# is pre-created (the workaround grew_match_quick needs), the script
# mistakes the stub for a checkout and never fetches the frontend. We
# apply small branding/UX patches on top (DELPH-IN Grammary links in
# the corpus dropdown and navbar — see doc/grew-match.md).
pinned_checkout grew_match_quick/local_files/grew_match \
    https://github.com/grew-nlp/grew_match.git "$GM_COMMIT" \
    "$PWD/etc/grew_match.patch"
mkdir -p grew_match_quick/local_files/grew_match/instances
# serve the LTDB query snippets from the frontend (run.sh points
# config.json's snippets_url here after each start)
ln -sfn ../../../etc/grew_snippets \
    grew_match_quick/local_files/grew_match/snippets
