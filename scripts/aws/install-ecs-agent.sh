#!/usr/bin/env bash
# Join this Ubuntu EC2 instance to an ECS cluster using AWS's ecs-init package.
# Run as root on the instance. The instance needs an instance profile with
# AmazonEC2ContainerServiceforEC2Role (setup-staging-ecs.sh attaches one).
# Usage: install-ecs-agent.sh <cluster>
set -euo pipefail

CLUSTER="${1:?usage: install-ecs-agent.sh <cluster>}"
TOKEN=$(curl -fsS -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
REGION=$(curl -fsS -H "X-aws-ec2-metadata-token: ${TOKEN}" http://169.254.169.254/latest/meta-data/placement/region)

mkdir -p /etc/ecs
cat > /etc/ecs/ecs.config <<EOF
ECS_CLUSTER=${CLUSTER}
ECS_AVAILABLE_LOGGING_DRIVERS=["json-file","awslogs"]
ECS_LOGLEVEL=info
EOF

if ! dpkg -s amazon-ecs-init >/dev/null 2>&1; then
  curl -fsSL -o /tmp/amazon-ecs-init.deb \
    "https://s3.${REGION}.amazonaws.com/amazon-ecs-agent-${REGION}/amazon-ecs-init-latest.amd64.deb"
  dpkg -i /tmp/amazon-ecs-init.deb || apt-get install -f -y
  rm -f /tmp/amazon-ecs-init.deb
fi

UNIT=/lib/systemd/system/ecs.service
grep -q '^After=cloud-final.service' "$UNIT" || sed -i '/^\[Unit\]/a After=cloud-final.service' "$UNIT"
systemctl daemon-reload
systemctl enable --now ecs

for _ in $(seq 1 30); do
  if curl -fsS http://127.0.0.1:51678/v1/metadata 2>/dev/null | grep -q "\"Cluster\":\"${CLUSTER}\""; then
    echo "ECS agent registered with cluster ${CLUSTER}"
    curl -fsS http://127.0.0.1:51678/v1/metadata; echo
    exit 0
  fi
  sleep 5
done
echo "ECS agent did not register within 150s; check: journalctl -u ecs and /var/log/ecs/" >&2
exit 1
