#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || ! $1 =~ ^[[:alnum:]_][[:alnum:]_.@-]*$ ]]; then
  printf 'Укажите SSH-алиас или пользователь@хост.\n' >&2
  exit 2
fi
server=$1
cd -- "$(dirname -- "$0")/.."

if [[ ${CLOUD_USE_BUILT_ARTIFACT:-0} != 1 ]]; then
  make test
  make build LDFLAGS=-static
fi
binary=build/release/cloud
test -x "$binary"
test -s static/htmx.min.js
if ldd "$binary" >/dev/null 2>&1; then
  printf 'Нужен статический бинарник Cloud++.\n' >&2
  exit 1
fi

release=$(ssh -T -o BatchMode=yes "$server" 'set -eu
  test "$(id -un)" = cloud-deploy
  mktemp -d /srv/cloud/app/releases/build.XXXXXXXX')
[[ $release =~ ^/srv/cloud/app/releases/build\.[[:alnum:]]{8}$ ]]
rsync -rt -e 'ssh -o BatchMode=yes' -- "$binary" static "$server:$release/"

ssh -T -o BatchMode=yes "$server" bash -s -- "$release" <<'REMOTE'
set -euo pipefail
release=$1
root=/srv/cloud/app
test -s "$release/cloud"
test -s "$release/static/htmx.min.js"
chmod 755 "$release" "$release/cloud"
previous=$(readlink "$root/current")
ln -s "$release" "$release/.current"
mv -Tf "$release/.current" "$root/current"
if ! sudo -n /usr/bin/systemctl restart cloud.service ||
   ! curl -fsS --max-time 5 --retry 5 --retry-connrefused --retry-delay 1 http://127.0.0.1:8080/ >/dev/null; then
  ln -s "$previous" "$release/.rollback"
  mv -Tf "$release/.rollback" "$root/current"
  sudo -n /usr/bin/systemctl restart cloud.service
  printf 'Проверка Cloud++ не прошла. Выполнен откат.\n' >&2
  exit 1
fi
printf 'Cloud++: %s\nПредыдущий релиз: %s\n' "$release" "$previous"
REMOTE
