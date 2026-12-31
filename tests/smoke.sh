#!/bin/sh
set -eu
image="${1:?candidate image required}"
[ "$(docker image inspect --format '{{.Config.User}}' "$image")" = "1000:1000" ]
helper='golang@sha256:d545147393d9f53226bb60624f0f53a6173493c9d3eb456ec800e15b9152036e'
prefix="hhf-f3-syncthing-$$-$(date +%s)"
a='' b='' volumes='' net="$prefix-net" netcreated=''
cleanup(){ for id in "$a" "$b";do [ -z "$id" ]||docker rm -f -v "$id" >/dev/null 2>&1||true;done; [ -z "$netcreated" ]||docker network rm "$net" >/dev/null 2>&1||true;for v in $volumes;do docker volume rm "$v" >/dev/null 2>&1||true;done; }
trap cleanup EXIT INT TERM
create_volume(){ if docker volume inspect "$1" >/dev/null 2>&1;then exit 1;fi;docker volume create "$1" >/dev/null;volumes="$volumes $1"; }
for v in "$prefix-a-config" "$prefix-a-share" "$prefix-b-config" "$prefix-b-share";do create_volume "$v";done
if docker network inspect "$net" >/dev/null 2>&1;then exit 1;fi;docker network create --internal "$net" >/dev/null;netcreated=1
docker run --rm --network none "$image" --version | grep -F 'v2.2.0'
if docker run --rm --network none --read-only --tmpfs /tmp:mode=1777 "$image";then echo 'first-run no-auth accepted' >&2;exit 1;fi
export SYNCTHING_PASSWORD='hhf-synthetic-syncthing-acceptance'
key1=$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')
key2=$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')
export SYNCTHING_API_KEY="$key1"
a=$(docker run -d --network "$net" --network-alias peer-a --read-only --security-opt no-new-privileges --cap-drop ALL --tmpfs /tmp:mode=1777 -e SYNCTHING_PASSWORD -e SYNCTHING_API_KEY -v "$prefix-a-config:/syncthing/etc" -v "$prefix-a-share:/syncthing/share" "$image")
export SYNCTHING_API_KEY="$key2"
b=$(docker run -d --network "$net" --network-alias peer-b --read-only --security-opt no-new-privileges --cap-drop ALL --tmpfs /tmp:mode=1777 -e SYNCTHING_PASSWORD -e SYNCTHING_API_KEY -v "$prefix-b-config:/syncthing/etc" -v "$prefix-b-share:/syncthing/share" "$image")
wait_http(){ n=0;until docker exec "$1" /usr/local/bin/http-probe http://127.0.0.1:8384/rest/noauth/health >/dev/null 2>&1;do n=$((n+1));[ "$n" -lt 35 ]||{ docker logs "$1" >&2;exit 1;};sleep 1;done; }
wait_http "$a";wait_http "$b"
aid=$(docker exec "$a" /usr/local/bin/syncthing device-id --config=/syncthing/etc --data=/syncthing/var)
bid=$(docker exec "$b" /usr/local/bin/syncthing device-id --config=/syncthing/etc --data=/syncthing/var)
[ -n "$aid" ];[ -n "$bid" ];[ "$aid" != "$bid" ]
configure(){
 id="$1";export TEST_API_KEY="$2" PEER_ID="$3" PEER_HOST="$4"
 docker run --rm --network "container:$id" --read-only -e TEST_API_KEY -e PEER_ID -e PEER_HOST "$helper" python3 -c '
import urllib.request, urllib.error, json, os, copy
base="http://127.0.0.1:8384/rest/"
try:
 urllib.request.urlopen(base+"system/status",timeout=5)
 raise RuntimeError("unauthenticated API was accepted")
except urllib.error.HTTPError as e: assert e.code in (401,403)
headers={"X-API-Key":os.environ["TEST_API_KEY"],"Content-Type":"application/json"}
def call(path,body=None):
 req=urllib.request.Request(base+path,headers=headers,data=None if body is None else json.dumps(body).encode(),method="GET" if body is None else "PUT")
 with urllib.request.urlopen(req,timeout=10) as r:
  assert r.status==200
  return json.load(r) if body is None else None
status=call("system/status"); assert status.get("myID")
c=call("config")
peer=os.environ["PEER_ID"]; host=os.environ["PEER_HOST"]
dev=copy.deepcopy(c["defaults"]["device"]);dev.update({"deviceID":peer,"name":host,"addresses":["tcp://"+host+":22000"],"compression":"metadata"});c["devices"].append(dev)
folder=next((x for x in c["folders"] if x["id"]=="default"),None)
if folder is None: folder=copy.deepcopy(c["defaults"]["folder"]);folder.update({"id":"default","label":"HHF synthetic sync","path":"/syncthing/share","devices":[{"deviceID":status["myID"]}]});c["folders"].append(folder)
assert folder["path"]=="/syncthing/share"
folder["devices"].append({"deviceID":peer})
opts=c["options"];opts["globalAnnounceEnabled"]=False;opts["localAnnounceEnabled"]=False;opts["relaysEnabled"]=False;opts["natEnabled"]=False;opts["listenAddresses"]=["tcp://0.0.0.0:22000"]
call("config",c)
'
}
configure "$a" "$key1" "$bid" peer-b
configure "$b" "$key2" "$aid" peer-a
docker run --rm --user 1000:1000 --network none --read-only -v "$prefix-a-share:/share" "$helper" sh -ec 'printf "HHF_SYNCTHING_SYNC\n" > /share/fixture.txt'
n=0
until docker run --rm --network none --read-only -v "$prefix-b-share:/share:ro" "$helper" sh -ec 'test "$(cat /share/fixture.txt)" = HHF_SYNCTHING_SYNC' >/dev/null 2>&1;do n=$((n+1));[ "$n" -lt 60 ]||{ echo 'peer sync failed' >&2;exit 1;};sleep 1;done
docker stop "$a" >/dev/null;docker start "$a" >/dev/null;wait_http "$a"
[ "$(docker exec "$a" /usr/local/bin/syncthing device-id --config=/syncthing/etc --data=/syncthing/var)" = "$aid" ]
echo 'PASS Syncthing secure first run, unauthorized API rejection, authenticated API, two internal peers synchronize synthetic file, persisted device identity.'
