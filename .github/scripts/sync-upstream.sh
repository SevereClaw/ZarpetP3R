#!/usr/bin/env bash
# Pulls the latest zapret-discord-youtube release (Flowseal) into ZarpetP3R.
#
# Upstream files are merged 3-way: old upstream tag (our base) -> new upstream tag,
# applied on top of our tree. Files we never changed are simply replaced, files we
# changed (service.bat) are merged with git merge-file. Clean merge: commit to main
# and start the Release workflow. Conflicts: push a branch and open an issue.
set -euo pipefail

UP=Flowseal/zapret-discord-youtube
REPO=${GITHUB_REPOSITORY:-SevereClaw/ZarpetP3R}
OUT=${GITHUB_OUTPUT:-/dev/null}

cur=$(grep -oP 'set "LOCAL_VERSION=\K[^"]+' service.bat | head -1)
base=${cur%%-p5r*}
latest=${SYNC_LATEST:-$(gh api "repos/$UP/releases/latest" --jq .tag_name)}
echo "ZarpetP3R $cur (based on $base), upstream release $latest"

newest=$(printf '%s\n%s\n' "$base" "$latest" | sort -V | tail -1)
if [ "$latest" = "$base" ] || [ "$newest" != "$latest" ]; then
  echo "Up to date."
  echo "updated=false" >> "$OUT"
  exit 0
fi

work=$(mktemp -d)
git -c advice.detachedHead=false clone -q --depth 1 --branch "$latest" "https://github.com/$UP" "$work/new"
git -c advice.detachedHead=false clone -q --depth 1 --branch "$base" "https://github.com/$UP" "$work/old"

# our "Auto TLS" profile sits in every strategy: take it out for the merge, put it back after
pwsh -NoProfile -File .github/scripts/auto-profile.ps1 -Remove

# the same set of files upstream puts into its release zip
bundle() { (cd "$1" && { find bin lua lists utils -type f 2>/dev/null; ls -1 -- *.bat; } | sort -u); }
bundle "$work/new" > "$work/new.txt"
bundle "$work/old" > "$work/old.txt"

crlf() { python3 -c "import sys;p=sys.argv[1];b=open(p,'rb').read().replace(b'\r\n',b'\n').replace(b'\n',b'\r\n');open(p,'wb').write(b)" "$1"; }
is_text() { case "$1" in *.bat|*.cmd|*.ps1|*.txt|*.lua|*.md) return 0;; *) return 1;; esac; }

conflicts=()
changed=()
added=()
removed=()

while IFS= read -r f; do
  new="$work/new/$f"; old="$work/old/$f"; ours="$f"
  if [ ! -e "$ours" ]; then
    mkdir -p "$(dirname "$ours")"; cp "$new" "$ours"; added+=("$f"); continue
  fi
  if [ -e "$old" ] && cmp -s "$old" "$new"; then
    continue                                   # upstream did not touch it
  fi
  if [ ! -e "$old" ] || cmp -s "$ours" "$old"; then
    cmp -s "$ours" "$new" || { cp "$new" "$ours"; changed+=("$f"); }
    continue                                   # we did not touch it: take upstream
  fi
  # both sides changed the file
  if ! is_text "$f"; then conflicts+=("$f (binary)"); continue; fi
  b="$work/merge.base"; t="$work/merge.theirs"
  cp "$old" "$b"; cp "$new" "$t"
  if [[ "$f" == *.bat ]]; then crlf "$b"; crlf "$t"; crlf "$ours"; fi
  if [ "$f" = "service.bat" ]; then
    # our version line differs by design: align it with the base before merging
    sed -i -E "s/^set \"LOCAL_VERSION=[^\"]*\"/set \"LOCAL_VERSION=$base\"/" "$ours"
  fi
  if git merge-file -L ZarpetP3R -L "upstream $base" -L "upstream $latest" "$ours" "$b" "$t"; then
    changed+=("$f (merged)")
  else
    conflicts+=("$f")
  fi
done < "$work/new.txt"

# files upstream deleted (only those that came from upstream)
while IFS= read -r f; do
  if ! grep -qxF -- "$f" "$work/new.txt" && [ -e "$f" ]; then
    git rm -q -- "$f"; removed+=("$f")
  fi
done < "$work/old.txt"

if [ "${#conflicts[@]}" -eq 0 ]; then pwsh -NoProfile -File .github/scripts/auto-profile.ps1; fi

newver="$latest-p5r.1"
sed -i -E "s/^set \"LOCAL_VERSION=[^\"]*\"/set \"LOCAL_VERSION=$newver\"/" service.bat

list() { if [ "$#" -eq 0 ]; then echo "- нет"; else printf -- '- `%s`\n' "$@"; fi; }
upnotes=$(gh api "repos/$UP/releases/latest" --jq .body | sed 's/^/> /')

cat > .github/release-notes.md <<EOF
**ZarpetP3R $newver**: zapret-discord-youtube обновлён до **$latest** (Flowseal).

### Как запустить
1. Скачайте \`ZarpetP3R-$newver.zip\` ниже и распакуйте **целиком** в папку без кириллицы, например \`C:\\zapret\`.
2. Запустите **\`ZarpetP3R.exe\`** и разрешите права администратора.

Если ZarpetP3R уже стоит, он обновится сам (режим «САМО») или предложит обновиться.

### Изменения в zapret $latest
$upnotes

Полностью: https://github.com/$UP/releases/tag/$latest

### Файлы
Обновлены:
$(list "${changed[@]}")

Новые:
$(list "${added[@]}")

Удалены:
$(list "${removed[@]}")

_Сборка сделана автоматически workflow «Sync upstream zapret»._
EOF

git add -A
if [ "${#conflicts[@]}" -gt 0 ]; then
  branch="upstream-sync/$latest"
  git checkout -q -B "$branch"
  git commit -q -m "Sync zapret upstream $latest (conflicts)"
  git push -q -f origin "$branch"
  title="Обновление zapret до $latest: нужен ручной мердж"
  if [ -z "$(gh issue list -R "$REPO" --state open --search "$title in:title" --json number --jq '.[].number')" ]; then
    gh issue create -R "$REPO" --title "$title" --body "$(printf 'Вышел zapret %s, но автоматически слить не получилось.\n\nКонфликты:\n%s\n\nВетка с маркерами конфликтов: `%s`. После ручного слияния в main запустите Actions → Release.\n' "$latest" "$(list "${conflicts[@]}")" "$branch")"
  fi
  echo "Conflicts in: ${conflicts[*]}"
  echo "updated=conflict" >> "$OUT"
  exit 0
fi

git commit -q -m "Sync zapret upstream $latest

Updated: ${changed[*]:-none}
Added: ${added[*]:-none}
Removed: ${removed[*]:-none}"
git push -q origin HEAD:main
gh workflow run release.yml -R "$REPO" --ref main
echo "Released $newver"
echo "updated=true" >> "$OUT"
