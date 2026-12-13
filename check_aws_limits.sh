#!/usr/bin/env bash
set -uo pipefail

REGION="${AWS_REGION:-ap-northeast-2}"
echo "=== [1] 호출자 자격증명 및 계정 확인 ==="
aws sts get-caller-identity

echo -e "\n=== [2] VPC 및 서브넷 존재 여부 ==="
aws ec2 describe-vpcs --region "${REGION}" \
  --query "Vpcs[].{VpcId:VpcId,IsDefault:IsDefault,Cidr:CidrBlock}" --output table

echo -e "\n=== [3] 사전 생성된 EC2 Instance Profile 목록 ==="
aws iam list-instance-profiles \
  --query "InstanceProfiles[].InstanceProfileName" --output table 2>/dev/null || echo "[WARN] iam:ListInstanceProfiles 권한 없음"

echo -e "\n=== [4] 인스턴스 타입 및 Spot 허용 여부 (--dry-run 검증) ==="
AMI_ID=$(aws ec2 describe-images --region "${REGION}" --owners 099720109477 \
  --filters "Name=name,Values=ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*" \
  --query "Images | sort_by(@, &CreationDate)[-1].ImageId" --output text)

for ITYPE in r6i.xlarge r6i.large m6i.xlarge t3.2xlarge t3.xlarge; do
  OUT=$(aws ec2 run-instances --region "${REGION}" --dry-run \
    --image-id "${AMI_ID}" --instance-type "${ITYPE}" 2>&1 || true)
  if echo "${OUT}" | grep -q "DryRunOperation"; then
    echo "  [OK]   ${ITYPE} (On-Demand 허용)"
  else
    echo "  [DENY] ${ITYPE} -> $(echo "${OUT}" | tr '\n' ' ' | cut -c1-110)"
  fi
done

SPOT_OUT=$(aws ec2 run-instances --region "${REGION}" --dry-run \
  --image-id "${AMI_ID}" --instance-type "r6i.large" \
  --instance-market-options '{"MarketType":"spot"}' 2>&1 || true)
if echo "${SPOT_OUT}" | grep -q "DryRunOperation"; then
  echo "  [OK]   Spot Market 허용"
else
  echo "  [DENY] Spot Market 제한 -> $(echo "${SPOT_OUT}" | tr '\n' ' ' | cut -c1-110)"
fi

echo -e "\n=== [5] 기존 CloudTrail / WAFv2 Web ACL 현황 ==="
aws cloudtrail describe-trails --region "${REGION}" \
  --query "trailList[].{Name:Name,S3Bucket:S3BucketName}" --output table 2>/dev/null || echo "[WARN] CloudTrail 조회 권한 없음"
aws wafv2 list-web-acls --scope REGIONAL --region "${REGION}" \
  --query "WebACLs[].{Name:Name,Id:Id}" --output table 2>/dev/null || echo "[WARN] WAFv2 조회 권한 없음"