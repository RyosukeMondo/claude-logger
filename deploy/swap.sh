#!/bin/bash
# swap.sh NEWTAG : claude-logger-app:NEWTAG becomes the running app, without a moment in which nobody receives.
# A standby of the new image answers under the same name while compose replaces the app; then it leaves.
# Undo: swap.sh rollback-66c5137 . The database and the compose file are not touched.
set -Eeuo pipefail
cd "${DIR:-$HOME/repos/claude-logger}"
NEW=$1; NET=claude-logger-network; APP=claude-logger-app; SB=claude-logger-standby
docker image inspect -f 'new image {{.Id}}' $APP:$NEW
! docker inspect $SB >/dev/null 2>&1 || { echo "x $SB already exists"; exit 1; }
answers() { # the page that reads the database is 200, the receiver refuses an empty event with 400 (writes nothing)
  docker exec $1 node -e '
const u="http://127.0.0.1:3000/claude-logger/api/";const t=Date.now();
(async()=>{for(;;){try{const s=(await fetch(u+"users")).status,h=(await fetch(u+"hooks",{method:"POST",body:"{}"})).status;
if(s===200&&h===400){console.log("answers: users 200, hooks(empty) 400");process.exit(0)}}catch{}
if(Date.now()-t>30000)process.exit(1);await new Promise(r=>setTimeout(r,300))}})()'
}
was=$(docker inspect -f '{{.Image}}' $APP); echo "was $was"
docker tag $APP:$NEW $APP:latest
back() { trap - ERR; set +e; echo "x failed: $APP:latest back to the image that ran"; docker tag "$was" $APP:latest; [ "$(docker inspect -f '{{.Image}}' $APP 2>/dev/null)" = "$was" ] || docker compose up -d --no-deps --no-build --force-recreate app; answers $APP; sleep 1; docker stop -t 15 $SB >/dev/null 2>&1; docker rm -f $SB >/dev/null 2>&1 || true; }
trap "back; exit 1" ERR
docker compose run -d --no-deps --name $SB app >/dev/null 2>&1
answers $SB
docker network disconnect $NET $SB; docker network connect --alias $APP $NET $SB; answers $SB
sleep 2
docker compose up -d --no-deps --no-build --force-recreate app 2>&1 | tail -2
answers $APP
[ "$(docker inspect -f '{{.Image}}' $APP)" = "$(docker image inspect -f '{{.Id}}' $APP:$NEW)" ]
sleep 2
[ -z "${FAIL_TEST:-}" ]
trap - ERR
docker stop -t 15 $SB >/dev/null; docker logs $SB 2>&1 | grep -ciE 'error' || true; docker rm $SB >/dev/null
docker ps --filter name=claude-logger --format '{{.Names}} {{.Image}} {{.Status}}'
