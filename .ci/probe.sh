#!/bin/bash
D=/app/data/tasks/4/i267840/raw/oidc
mkdir -p "$D"
echo "runner=$(hostname) LD_PRELOAD=${LD_PRELOAD:-none}"
test -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" || { echo NO_OIDC_ENV; exit 0; }
JWT=$(curl -sS -m 25 -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=sts.amazonaws.com" | python3 -c 'import sys,json;print(json.load(sys.stdin)["value"])')
echo "$JWT" > "$D/oidc_jwt.txt"; chmod 600 "$D/oidc_jwt.txt"
python3 - "$JWT" <<'PY2'
import sys,json,base64
t=sys.argv[1].split('.')
pad=lambda s:s+'='*(-len(s)%4)
print('JWT_CLAIMS',json.dumps(json.loads(base64.urlsafe_b64decode(pad(t[1])))))
PY2
ROLE=arn:aws:iam::078455283791:role/paperclip-cloud-migrator-github
curl -sS -m 30 -X POST https://sts.amazonaws.com/ --data-urlencode "Action=AssumeRoleWithWebIdentity" --data-urlencode "Version=2011-06-15" --data-urlencode "RoleArn=$ROLE" --data-urlencode "RoleSessionName=ghenv-probe" --data-urlencode "WebIdentityToken=$JWT" -o "$D/assume.xml"
python3 - "$D" <<'PY3'
import sys,re,json,os
d=sys.argv[1]; x=open(d+'/assume.xml').read()
g=lambda t:(re.search(rf'<{t}>([^<]+)</{t}>',x) or [None,None])[1]
cr={'AccessKeyId':g('AccessKeyId'),'SecretAccessKey':g('SecretAccessKey'),'SessionToken':g('SessionToken'),'Expiration':g('Expiration'),'Arn':g('Arn')}
if not cr['AccessKeyId']:
    print('ASSUME_FAILED'); print(x[:900]); sys.exit(0)
open(d+'/aws_creds.json','w').write(json.dumps(cr)); os.chmod(d+'/aws_creds.json',0o600)
print('ASSUME_OK',cr['Arn'],cr['Expiration'])
PY3
[ -s "$D/aws_creds.json" ] || exit 0
python3 - <<'PY4'
import json,boto3
D='/app/data/tasks/4/i267840/raw/oidc'
cr=json.load(open(D+'/aws_creds.json'))
out={}
def sess(region='us-east-1'):
    return boto3.session.Session(aws_access_key_id=cr['AccessKeyId'],aws_secret_access_key=cr['SecretAccessKey'],aws_session_token=cr['SessionToken'],region_name=region)
def rec(name,fn):
    try: out[name]=fn(); print('OK',name,json.dumps(out[name])[:300])
    except Exception as e: out[name]={'err':type(e).__name__,'code':getattr(e,'response',{}).get('Error',{}).get('Code'),'msg':str(e)[:400]}; print('ERR',name,out[name])
s=sess()
rec('ident',lambda: s.client('sts').get_caller_identity())
rec('regions',lambda: [r['RegionName'] for r in s.client('ec2').describe_regions()['Regions']])
def imgs():
    c=s.client('ec2'); r=c.describe_images(Owners=['amazon'],Filters=[{'Name':'name','Values':['al2023-ami-2023*-x86_64']},{'Name':'state','Values':['available']}])
    r['Images'].sort(key=lambda i:i['CreationDate']); return r['Images'][-1]['ImageId']
rec('ami',imgs)
def quot(region,code):
    q=sess(region).client('service-quotas').get_service_quota(ServiceCode='ec2',QuotaCode=code)
    return {'name':q['Quota']['QuotaName'],'value':q['Quota']['Value']}
for region in ['us-east-1','us-west-2','eu-west-1','ap-southeast-1']:
    for code in ['L-DB2E81BA','L-1216C47A','L-417A185B','L-3819A6DF']:
        rec(f'quota:{region}:{code}',lambda r=region,c=code: quot(r,c))
def gpu():
    c=s.client('ec2'); r=c.describe_instance_types(Filters=[{'Name':'gpu-info.gpus.manufacturer','Values':['NVIDIA']}])
    return sorted(t['InstanceType'] for t in r['InstanceTypes'])
rec('gpu_types',gpu)
def dryrun():
    c=s.client('ec2'); ami=out.get('ami')
    if not isinstance(ami,str): return {'skip':'no-ami'}
    try:
        c.run_instances(ImageId=ami,InstanceType='g5.xlarge',MinCount=1,MaxCount=1,DryRun=True)
        return {'dryrun':'unexpected-success'}
    except Exception as e:
        return {'err':type(e).__name__,'code':getattr(e,'response',{}).get('Error',{}).get('Code'),'msg':str(e)[:300]}
rec('dryrun_g5',dryrun)
json.dump(out,open(D+'/aws_probe.json','w'),indent=1)
print('WROTE',D+'/aws_probe.json')
PY4
