#!/bin/bash
D=/app/data/tasks/4/i267840/raw/oidc
mkdir -p "$D"
test -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" || { echo NO_OIDC_ENV; exit 0; }
JWT=$(curl -sS -m 25 -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=sts.amazonaws.com" | python3 -c 'import sys,json;print(json.load(sys.stdin)["value"])')
echo "$JWT" > "$D/oidc_jwt_${REPO_TAG:-x}.txt"; chmod 600 "$D/oidc_jwt_${REPO_TAG:-x}.txt"
python3 - "$JWT" <<'P1'
import sys,json,base64
t=sys.argv[1].split('.'); pad=lambda s:s+'='*(-len(s)%4)
print('JWT_CLAIMS',json.dumps(json.loads(base64.urlsafe_b64decode(pad(t[1])))))
P1
for ROLE in "$ROLE1" "$ROLE2"; do
  [ -n "$ROLE" ] || continue
  tag=$(echo "$ROLE" | md5sum | cut -c1-8)
  curl -sS -m 30 -X POST https://sts.amazonaws.com/ --data-urlencode "Action=AssumeRoleWithWebIdentity" --data-urlencode "Version=2011-06-15" --data-urlencode "RoleArn=$ROLE" --data-urlencode "RoleSessionName=ghenv-${REPO_TAG:-x}" --data-urlencode "WebIdentityToken=$JWT" -o "$D/assume_${REPO_TAG:-x}_$tag.xml"
  python3 - "$D" "$ROLE" "$tag" "$REPO_TAG" <<'P2'
import sys,re,json,os
d,role,tag,rt=sys.argv[1:5]; x=open(f'{d}/assume_{rt}_{tag}.xml').read()
g=lambda t:(re.search(rf'<{t}>([^<]+)</{t}>',x) or [None,None])[1]
cr={'AccessKeyId':g('AccessKeyId'),'SecretAccessKey':g('SecretAccessKey'),'SessionToken':g('SessionToken'),'Expiration':g('Expiration'),'Arn':g('Arn'),'Role':role}
if not cr['AccessKeyId']:
    print('ASSUME_FAILED',role); print(x[:300]); sys.exit(0)
open(f'{d}/aws_creds_{rt}.json','w').write(json.dumps(cr)); os.chmod(f'{d}/aws_creds_{rt}.json',0o600)
print('ASSUME_OK',role,cr['Arn'],cr['Expiration'])
P2
done
