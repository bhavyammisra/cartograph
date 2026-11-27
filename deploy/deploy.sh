#!/bin/bash
# Runs on YOUR machine, with the AWS CLI signed in (aws configure sso / aws login).
# Usage: deploy/deploy.sh budget <email> | groq-key | up | status | stop | start | teardown
set -euo pipefail
export AWS_REGION=${AWS_REGION:-ap-south-1}
STACK=cartograph
cd "$(dirname "$0")"

out() { aws cloudformation describe-stacks --stack-name $STACK \
          --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text; }

case "${1:-}" in
  budget) # $1/month cost budget: email at 80% of actual spend and 100% of forecast (any real charge)
    email=${2:?usage: deploy.sh budget you@example.com}
    account=$(aws sts get-caller-identity --query Account --output text)
    note() { echo "{\"Notification\":{\"NotificationType\":\"$1\",\"ComparisonOperator\":\"GREATER_THAN\",\"Threshold\":$2,\"ThresholdType\":\"PERCENTAGE\"},\"Subscribers\":[{\"SubscriptionType\":\"EMAIL\",\"Address\":\"$email\"}]}"; }
    aws budgets create-budget --account-id "$account" \
      --budget '{"BudgetName":"cartograph-1usd","BudgetLimit":{"Amount":"1","Unit":"USD"},"TimeUnit":"MONTHLY","BudgetType":"COST"}' \
      --notifications-with-subscribers "[$(note ACTUAL 80),$(note FORECASTED 100)]"
    echo "Budget created: alerts go to $email" ;;
  groq-key) # stored encrypted in SSM Parameter Store; never in the repo or the template
    read -rsp "Groq API key (input hidden): " key; echo
    aws ssm put-parameter --name /cartograph/groq-api-key --type SecureString --overwrite \
      --value "$key" > /dev/null
    echo "Saved to /cartograph/groq-api-key" ;;
  up) # create or update the stack; first boot then builds and indexes (~20-40 min)
    aws cloudformation deploy --stack-name $STACK --template-file aws.yml \
      --capabilities CAPABILITY_IAM ${OIDC:+--parameter-overrides CreateGitHubOidcProvider=$OIDC}
    echo "URL: $(out Url)  (HTTPS works once first boot finishes)"
    echo "For GitHub Actions, set repo variables AWS_DEPLOY_ROLE=$(out DeployRoleArn)"
    echo "  AWS_INSTANCE_ID=$(out InstanceId) AWS_REDEPLOY_DOCUMENT=$(out RedeployDocument) AWS_REGION=$AWS_REGION" ;;
  status)
    id=$(out InstanceId)
    aws ec2 describe-instances --instance-ids "$id" \
      --query 'Reservations[0].Instances[0].[InstanceType,State.Name]' --output text
    echo "URL: $(out Url)" ;;
  stop) # compute billing stops; the disk (~$1.60/mo) and IP address (~$3.65/mo) still cost
    aws ec2 stop-instances --instance-ids "$(out InstanceId)" > /dev/null; echo "Stopping." ;;
  start) # containers restart by themselves (restart: unless-stopped)
    aws ec2 start-instances --instance-ids "$(out InstanceId)" > /dev/null; echo "Starting." ;;
  teardown) # deletes everything the stack made: instance, disk, IP, roles. Charges go to $0.
    aws cloudformation delete-stack --stack-name $STACK
    aws cloudformation wait stack-delete-complete --stack-name $STACK
    echo "Stack deleted. Left behind (free): the budget and /cartograph/groq-api-key." ;;
  *) sed -n 2,3p "$0"; exit 1 ;;
esac
