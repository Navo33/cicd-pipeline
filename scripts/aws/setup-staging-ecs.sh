#!/usr/bin/env bash
# Create or update the AWS resources that let a GitHub repository deploy its
# staging environment to Amazon ECS running on an existing EC2 instance.
# Safe to re-run. Needs AWS CLI credentials and the GitHub CLI.
#
# Usage: setup-staging-ecs.sh <owner/repo> <ec2-instance-id> [host-port]
# Env:   ECS_CLUSTER (default: staging), AWS_REGION (default: CLI region)
set -euo pipefail

REPO="${1:?usage: setup-staging-ecs.sh <owner/repo> <ec2-instance-id> [host-port]}"
INSTANCE_ID="${2:?ec2 instance id required}"
HOST_PORT="${3:-3000}"
CONTAINER_PORT=3000
CLUSTER="${ECS_CLUSTER:-staging}"
REGION="${AWS_REGION:-$(aws configure get region)}"
export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"

NAME=$(echo "${REPO##*/}" | tr '[:upper:]' '[:lower:]')
SERVICE="${NAME}-staging"
FAMILY="${NAME}-staging"
CONTAINER="app"
LOG_GROUP="/ecs/${NAME}-staging"
INSTANCE_ROLE="ecsInstanceRole-${CLUSTER}"
DEPLOY_ROLE="github-${NAME}-staging-deploy"
OIDC_HOST="token.actions.githubusercontent.com"

ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
ECR_URI="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com/${NAME}"
OIDC_ARN="arn:aws:iam::${ACCOUNT}:oidc-provider/${OIDC_HOST}"
step() { echo "==> $*"; }

step "ECR repository ${NAME}"
aws ecr describe-repositories --repository-names "$NAME" >/dev/null 2>&1 ||
  aws ecr create-repository --repository-name "$NAME" \
    --image-scanning-configuration scanOnPush=true >/dev/null
aws ecr put-lifecycle-policy --repository-name "$NAME" --lifecycle-policy-text '{
  "rules": [
    {"rulePriority": 1, "description": "Drop untagged images after 1 day",
     "selection": {"tagStatus": "untagged", "countType": "sinceImagePushed", "countUnit": "days", "countNumber": 1},
     "action": {"type": "expire"}},
    {"rulePriority": 2, "description": "Keep the 10 most recent images",
     "selection": {"tagStatus": "any", "countType": "imageCountMoreThan", "countNumber": 10},
     "action": {"type": "expire"}}
  ]}' >/dev/null

step "CloudWatch log group ${LOG_GROUP} (7-day retention)"
aws logs create-log-group --log-group-name "$LOG_GROUP" 2>/dev/null || true
aws logs put-retention-policy --log-group-name "$LOG_GROUP" --retention-in-days 7

step "ECS cluster ${CLUSTER}"
if [[ "$(aws ecs describe-clusters --clusters "$CLUSTER" --query 'clusters[0].status' --output text)" != "ACTIVE" ]]; then
  aws ecs create-cluster --cluster-name "$CLUSTER" >/dev/null
fi

step "Instance role ${INSTANCE_ROLE} on ${INSTANCE_ID}"
if ! aws iam get-role --role-name "$INSTANCE_ROLE" >/dev/null 2>&1; then
  aws iam create-role --role-name "$INSTANCE_ROLE" --assume-role-policy-document '{
    "Version": "2012-10-17",
    "Statement": [{"Effect": "Allow", "Principal": {"Service": "ec2.amazonaws.com"}, "Action": "sts:AssumeRole"}]
  }' >/dev/null
fi
aws iam attach-role-policy --role-name "$INSTANCE_ROLE" \
  --policy-arn arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role
if ! aws iam get-instance-profile --instance-profile-name "$INSTANCE_ROLE" >/dev/null 2>&1; then
  aws iam create-instance-profile --instance-profile-name "$INSTANCE_ROLE" >/dev/null
  aws iam add-role-to-instance-profile --instance-profile-name "$INSTANCE_ROLE" --role-name "$INSTANCE_ROLE"
fi
CURRENT_PROFILE=$(aws ec2 describe-iam-instance-profile-associations \
  --filters "Name=instance-id,Values=${INSTANCE_ID}" "Name=state,Values=associated" \
  --query 'IamInstanceProfileAssociations[0].IamInstanceProfile.Arn' --output text)
if [[ "$CURRENT_PROFILE" == "None" ]]; then
  for attempt in 1 2 3 4 5 6; do
    aws ec2 associate-iam-instance-profile --instance-id "$INSTANCE_ID" \
      --iam-instance-profile "Name=${INSTANCE_ROLE}" >/dev/null 2>&1 && break
    echo "    waiting for the new instance profile to propagate (attempt ${attempt})"
    sleep 10
  done
elif [[ "$CURRENT_PROFILE" != *"/${INSTANCE_ROLE}" ]]; then
  echo "    instance already has profile ${CURRENT_PROFILE}; attach AmazonEC2ContainerServiceforEC2Role to its role instead" >&2
fi

step "GitHub OIDC provider"
aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$OIDC_ARN" >/dev/null 2>&1 ||
  aws iam create-open-id-connect-provider --url "https://${OIDC_HOST}" --client-id-list sts.amazonaws.com >/dev/null

step "Deploy role ${DEPLOY_ROLE} (only ${REPO}, environment staging)"
# GitHub may put immutable owner/repo IDs in the token subject; ask for the exact prefix.
SUB_PREFIX=$(gh api "repos/${REPO}/actions/oidc/customization/sub" --jq '.sub_claim_prefix // empty' 2>/dev/null || true)
SUB_PREFIX="${SUB_PREFIX:-repo:${REPO}}"
echo "    OIDC subject: ${SUB_PREFIX}:environment:staging"
TRUST=$(cat <<JSON
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": {"Federated": "${OIDC_ARN}"},
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": {
        "${OIDC_HOST}:aud": "sts.amazonaws.com",
        "${OIDC_HOST}:sub": "${SUB_PREFIX}:environment:staging"
      }
    }
  }]
}
JSON
)
if aws iam get-role --role-name "$DEPLOY_ROLE" >/dev/null 2>&1; then
  aws iam update-assume-role-policy --role-name "$DEPLOY_ROLE" --policy-document "$TRUST"
else
  aws iam create-role --role-name "$DEPLOY_ROLE" --assume-role-policy-document "$TRUST" \
    --description "GitHub Actions staging deploys for ${REPO}" >/dev/null
fi
PERMISSIONS=$(cat <<JSON
{
  "Version": "2012-10-17",
  "Statement": [
    {"Sid": "EcrLogin", "Effect": "Allow", "Action": "ecr:GetAuthorizationToken", "Resource": "*"},
    {"Sid": "EcrPushPull", "Effect": "Allow",
     "Action": ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer",
                "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload",
                "ecr:PutImage", "ecr:DescribeImages"],
     "Resource": "arn:aws:ecr:${REGION}:${ACCOUNT}:repository/${NAME}"},
    {"Sid": "TaskDefinitions", "Effect": "Allow",
     "Action": ["ecs:DescribeTaskDefinition", "ecs:RegisterTaskDefinition"], "Resource": "*"},
    {"Sid": "Service", "Effect": "Allow",
     "Action": ["ecs:UpdateService", "ecs:DescribeServices"],
     "Resource": "arn:aws:ecs:${REGION}:${ACCOUNT}:service/${CLUSTER}/${SERVICE}"}
  ]
}
JSON
)
aws iam put-role-policy --role-name "$DEPLOY_ROLE" --policy-name staging-deploy --policy-document "$PERMISSIONS"
DEPLOY_ROLE_ARN=$(aws iam get-role --role-name "$DEPLOY_ROLE" --query Role.Arn --output text)

step "Task definition ${FAMILY}"
if ! aws ecs describe-task-definition --task-definition "$FAMILY" >/dev/null 2>&1; then
  aws ecs register-task-definition --family "$FAMILY" --network-mode bridge \
    --requires-compatibilities EC2 --container-definitions "$(cat <<JSON
[{
  "name": "${CONTAINER}",
  "image": "${ECR_URI}:bootstrap",
  "essential": true,
  "memory": 256,
  "memoryReservation": 128,
  "portMappings": [{"containerPort": ${CONTAINER_PORT}, "hostPort": ${HOST_PORT}, "protocol": "tcp"}],
  "environment": [{"name": "PORT", "value": "${CONTAINER_PORT}"}],
  "healthCheck": {
    "command": ["CMD-SHELL", "wget -qO- http://127.0.0.1:${CONTAINER_PORT}/health || exit 1"],
    "interval": 10, "timeout": 3, "retries": 3, "startPeriod": 10
  },
  "logConfiguration": {
    "logDriver": "awslogs",
    "options": {"awslogs-group": "${LOG_GROUP}", "awslogs-region": "${REGION}", "awslogs-stream-prefix": "${CONTAINER}"}
  }
}]
JSON
)" >/dev/null
fi

step "ECS service ${SERVICE} (starts at 0 tasks; the first pipeline deploy scales it to 1)"
if [[ "$(aws ecs describe-services --cluster "$CLUSTER" --services "$SERVICE" --query 'services[0].status' --output text)" != "ACTIVE" ]]; then
  aws ecs create-service --cluster "$CLUSTER" --service-name "$SERVICE" \
    --task-definition "$FAMILY" --launch-type EC2 --desired-count 0 \
    --deployment-configuration 'minimumHealthyPercent=0,maximumPercent=100,deploymentCircuitBreaker={enable=true,rollback=true}' \
    >/dev/null
fi

step "Security group: allow port ${HOST_PORT}"
SG=$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].SecurityGroups[0].GroupId' --output text)
aws ec2 authorize-security-group-ingress --group-id "$SG" --protocol tcp --port "$HOST_PORT" \
  --cidr 0.0.0.0/0 >/dev/null 2>&1 || true

PUBLIC_IP=$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)

step "GitHub environment 'staging' variables for ${REPO}"
gh api -X PUT "repos/${REPO}/environments/staging" --silent
set_var() { gh variable set "$1" --env staging --repo "$REPO" --body "$2"; }
set_var AWS_REGION "$REGION"
set_var AWS_DEPLOY_ROLE_ARN "$DEPLOY_ROLE_ARN"
set_var ECR_REPOSITORY_URI "$ECR_URI"
set_var ECS_CLUSTER "$CLUSTER"
set_var ECS_SERVICE "$SERVICE"
set_var ECS_TASK_FAMILY "$FAMILY"
set_var ECS_CONTAINER_NAME "$CONTAINER"
set_var STAGING_URL "http://${PUBLIC_IP}:${HOST_PORT}"

cat <<EOF

Done.
  Cluster:      ${CLUSTER}
  Service:      ${SERVICE}
  Image repo:   ${ECR_URI}
  Deploy role:  ${DEPLOY_ROLE_ARN}
  Staging URL:  http://${PUBLIC_IP}:${HOST_PORT}

If the instance is not in the cluster yet, run on it as root:
  scripts/aws/install-ecs-agent.sh ${CLUSTER}
EOF
