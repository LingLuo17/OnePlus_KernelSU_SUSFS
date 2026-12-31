#!/usr/bin/env bash
# Offline tests of the same xargs workers used on runners.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
sync="$root/scripts/build/sync_kernel_sources.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
export GITHUB_REPOSITORY=owner/repo
mkdir -p bin project work
echo fixture > project/file
tar -czf input.tar.gz project/file
split -b "$(( ($(wc -c < input.tar.gz) + 1) / 2 ))" input.tar.gz part

# Keep network access disabled and force one bad download before retrying.
cat > bin/curl <<'EOF'
#!/usr/bin/env bash
case ${!#} in
  *.partaa|*.partab|*/bad.tar.gz) echo -n 200 ;;
  */broken.tar.gz) echo -n 503 ;;
  *) echo -n 404 ;;
esac
EOF
cat > bin/aria2c <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
while (( $# )); do
  case $1 in
    -d) dir=$2; shift ;;
    -i) list=$2; shift ;;
    -o) file=$2; shift ;;
    https://*) url=$1 ;;
  esac
  shift
done
if [[ -n ${list:-} ]]; then
  grep -q 'partaa$' "$list"
  grep -q 'partab$' "$list"
  grep -q 'out=archive-001$' "$list"
  cp partaa "$dir/archive-000"
  cp partab "$dir/archive-001"
else
  echo "$url" >> downloads
  if [[ $url == https://github.com/* ]]; then exit 1; fi
  cp input.tar.gz "$dir/$file"
fi
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > bin/sleep
chmod +x bin/*
export PATH="$PWD/bin:$PATH"
worker() {
  printf '%s\0' kernel "$1" "https://origin/$1" "$2" "$3" |
    xargs -0 -n 5 -P 2 bash "$sync" project work
}
worker 'source tree' '' strip
worker split tool.tar.gz keep
worker retry bad.tar.gz strip
worker unavailable broken.tar.gz strip
for path in 'source tree/file' split/project/file retry/file unavailable/file; do
  cmp project/file "$path"
done
grep -q 'github.com/owner/repo/.*bad.tar.gz' downloads
grep -q 'https://origin/retry' downloads
grep -q 'https://origin/unavailable' downloads
source "$sync"
printf '%s\0' linkfile '../source tree' common/kernel copyfile 'source tree/file' config > work/links
install_links work/links
cmp config common/kernel/file
# Check the top-level planner and EXIT trap as well as individual workers.
export RUNNER_TEMP="$tmp/runner temp"
mkdir -p "$RUNNER_TEMP"
python3() {
  [[ $2 == --plan && $3 == "$RUNNER_TEMP"/kernel-sync.* ]] || return 1
  echo "$3" > staging
  printf '%s\0' kernel staged https://origin/staged '' strip > "$3/projects"
  : > "$3/links"
}
export -f python3
bash "$sync"
cmp project/file staged/file
[[ -s staging && ! -e $(cat staging) ]]
echo 'Source sync tests passed'
