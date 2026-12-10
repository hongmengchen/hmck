#!/bin/sh
set -eu

bin=${1:?pass the release binary name}
installer=$(dirname "$0")/../install.sh
shell=$(command -v sh)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

printf '#!/bin/sh\nexit 0\n' > "$scratch/fixture"
printf 'previous binary\n' > "$scratch/original"
sha256sum=$(command -v sha256sum)
digest=$("$sha256sum" "$scratch/fixture")
digest=${digest%% *}
asset="${bin}_linux_amd64"

failed=0
for test_case in valid valid-shasum missing-file missing-entry malformed duplicate no-hasher hash-error mismatch; do
  dir="$scratch/$test_case"
  mkdir -p "$dir/bin" "$dir/tmp" "$dir/home" "$dir/install"
  cp "$scratch/original" "$dir/install/$bin"
  for cmd in awk chmod cp mkdir mktemp mv rm tr; do
    ln -s "$(command -v "$cmd")" "$dir/bin/$cmd"
  done
  cat > "$dir/bin/uname" <<'EOF'
#!/bin/sh
case "$1" in -s) printf 'Linux\n';; -m) printf 'x86_64\n';; *) exit 1;; esac
EOF
  cat > "$dir/bin/curl" <<'EOF'
#!/bin/sh
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) out=$2; shift 2 ;;
    *) url=$1; shift ;;
  esac
done
case "$url" in
  "https://github.com/hongmengchen/$BIN/releases/download/v0.1.0/checksums.txt")
    [ "$TEST_CASE" != missing-file ] || exit 22
    cp "$CASE_DIR/sums" "$out" ;;
  "https://github.com/hongmengchen/$BIN/releases/download/v0.1.0/${BIN}_linux_amd64")
    cp "$FIXTURE" "$out" ;;
  *) exit 2 ;;
esac
EOF
  chmod +x "$dir/bin/curl" "$dir/bin/uname"
  case "$test_case" in
    valid-shasum)
      printf '#!/bin/sh\nshift 2\nexec "$REAL_HASH" "$@"\n' > "$dir/bin/shasum"
      chmod +x "$dir/bin/shasum" ;;
    no-hasher) ;;
    hash-error)
      printf '#!/bin/sh\n"$REAL_HASH" "$@"\nexit 7\n' > "$dir/bin/sha256sum"
      chmod +x "$dir/bin/sha256sum" ;;
    *) ln -s "$sha256sum" "$dir/bin/sha256sum" ;;
  esac
  case "$test_case" in
    valid-shasum)
      printf '%s *%s\r\n' "$(printf '%s' "$digest" | tr '[:lower:]' '[:upper:]')" "$asset" > "$dir/sums" ;;
    missing-entry) printf '%s  other-file\n' "$digest" > "$dir/sums" ;;
    malformed) printf '%s  %s extra-field\n' "$digest" "$asset" > "$dir/sums" ;;
    duplicate) printf '%s  %s\n%s  %s\n' "$digest" "$asset" "$digest" "$asset" > "$dir/sums" ;;
    mismatch) printf '%064d  %s\n' 0 "$asset" > "$dir/sums" ;;
    *) printf '%s  %s\n' "$digest" "$asset" > "$dir/sums" ;;
  esac
  status=0
  env -i PATH="$dir/bin" HOME="$dir/home" TMPDIR="$dir/tmp" TEST_CASE="$test_case" \
    CASE_DIR="$dir" BIN="$bin" FIXTURE="$scratch/fixture" REAL_HASH="$sha256sum" \
    "$shell" "$installer" -v v0.1.0 -b "$dir/install" > "$dir/output" 2>&1 || status=$?
  set -- "$dir/tmp"/*
  clean=yes
  [ ! -e "$1" ] || clean=no
  case "$test_case" in
    valid|valid-shasum)
      if [ "$status" -eq 0 ] && [ "$clean" = yes ] && cmp -s "$scratch/fixture" "$dir/install/$bin"; then continue; fi ;;
    *)
      if [ "$status" -eq 1 ] && [ "$clean" = yes ] && cmp -s "$scratch/original" "$dir/install/$bin"; then continue; fi ;;
  esac
  printf '%s: unexpected result for %s (exit %s, temp clean: %s)\n' "$bin" "$test_case" "$status" "$clean" >&2
  cat "$dir/output" >&2
  failed=1
done
exit "$failed"
