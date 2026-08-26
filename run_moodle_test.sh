#!/bin/bash
# Dung mot Moodle THAT tro vao database da migrate, de kiem tra site co chay khong.
#
# Chay tren container rieng, port rieng, va mot BAN COPY cua moodledata — khong
# dung gi den site dang chay.
#
#   ./run_moodle_test.sh          # dung site test
#   ./run_moodle_test.sh stop     # dung va don dep
set -u
cd "$(dirname "$0")"
source scripts/lib.sh
load_cfg
SRC="${MDLTEST_SRC:-}"
DATA_SRC="${MDLTEST_DATA:-}"
CONTAINER="${MDLTEST_CONTAINER:-$PROJECT-web}"
PORT="${MDLTEST_PORT:-8899}"
NET="${MDLTEST_NET:-$PG_NETWORK}"
IMG="${MDLTEST_IMG:-moodlehq/moodle-php-apache:8.3}"
WORK=".smoketest"
USER="$PG_USER"; PW="$PG_PASSWORD"
# Cho phep tro sang database khac (vd ban vua restore tu file dump de kiem tra).
DB="${MDLTEST_DB:-$PG_DB}"

if [ "${1:-}" = "stop" ]; then
  docker rm -f "$CONTAINER" >/dev/null 2>&1 && echo "Da xoa container $CONTAINER."
  rm -rf "$WORK" && echo "Da xoa $WORK."
  exit 0
fi

[ -n "$SRC" ] || { echo "Chua co source Moodle. Dat MDLTEST_SRC=<duong-dan-source>."; exit 1; }
[ -d "$SRC" ] || { echo "Khong tim thay source Moodle: $SRC"; exit 1; }
[ -n "$DATA_SRC" ] || { echo "Chua co moodledata. Dat MDLTEST_DATA=<duong-dan-moodledata>."; exit 1; }

if [ ! -d "$WORK/moodledata" ]; then
  echo "Copy moodledata (mot lan, ~600MB)..."
  mkdir -p "$WORK"
  cp -a "$DATA_SRC" "$WORK/moodledata" 2>/dev/null || true
  # Xoa cache/session cu de Moodle sinh lai theo database moi.
  rm -rf "$WORK"/moodledata/cache/* "$WORK"/moodledata/localcache/* \
         "$WORK"/moodledata/sessions/* 2>/dev/null || true
  chmod -R 777 "$WORK/moodledata" 2>/dev/null || true
fi

docker rm -f "$CONTAINER" >/dev/null 2>&1
docker run -d --name "$CONTAINER" --network "$NET" \
  -v "$SRC":/var/www/html:ro \
  -v "$PWD/$WORK/moodledata":/var/www/moodledata \
  -e MOODLE_DOCKER_DBTYPE=pgsql -e MOODLE_DOCKER_DBNAME="$DB" \
  -e MOODLE_DOCKER_DBUSER="$USER" -e MOODLE_DOCKER_DBPASS="$PW" \
  -e MOODLE_DOCKER_WEB_HOST=localhost -e MOODLE_DOCKER_WEB_PORT="$PORT" \
  -e MOODLE_DOCKER_RUNNING=1 \
  -p "$PORT":80 "$IMG" >/dev/null || exit 1

echo -n "Cho Moodle san sang"
for i in $(seq 1 30); do
  code=$(curl -s -o /dev/null -w '%{http_code}' -L "http://localhost:$PORT/" 2>/dev/null || echo 000)
  [ "$code" = "200" ] && { echo " — san sang."; break; }
  printf "."; sleep 2
done
echo ""
for p in / /login/index.php /admin/index.php /course/index.php; do
  printf "  %-24s HTTP %s\n" "$p" \
    "$(curl -s -o /dev/null -w '%{http_code}' -L "http://localhost:$PORT$p")"
done
echo ""
echo "  Site test: http://localhost:$PORT"
echo "  Log PHP  : docker logs $CONTAINER"
echo "  Don dep  : ./run_moodle_test.sh stop"
