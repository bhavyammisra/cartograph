#!/bin/bash
# Runs ON the EC2 instance (first boot, and each GitHub Actions redeploy via SSM Run Command).
# Pulls main, makes sure Prettier is checked out at the evaluated commit, and (re)starts the stack.
set -euo pipefail
export PATH="$PATH:/snap/bin" # aws-cli is a snap; SSM Run Command's PATH may lack it
cd /opt/cartograph
# shellcheck source=/dev/null
set -a; . /etc/cartograph.env; set +a # AWS_DEFAULT_REGION, SITE_HOST (written by aws.yml)

git pull --ff-only

PRETTIER=519ce945893d309eed67b027156d8bdef23e56c0 # the commit eval/prettier/RESULTS.md used
if [ "$(git -C targets/prettier rev-parse HEAD 2>/dev/null)" != "$PRETTIER" ]; then
  rm -rf targets/prettier
  git init -q targets/prettier
  git -C targets/prettier fetch -q --depth 1 https://github.com/prettier/prettier "$PRETTIER"
  git -C targets/prettier checkout -q FETCH_HEAD
fi

GROQ_API_KEY=$(aws ssm get-parameter --name /cartograph/groq-api-key --with-decryption \
  --query Parameter.Value --output text)
export GROQ_API_KEY

docker compose -f docker-compose.yml -f deploy/docker-compose.aws.yml up -d --build --remove-orphans
docker image prune -f # old builds fill the 20 GB disk otherwise
