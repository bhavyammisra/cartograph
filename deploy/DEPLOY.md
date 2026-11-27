# Deploying Cartograph on AWS

One EC2 instance runs the normal `docker compose` stack with an extra layer (`deploy/docker-compose.aws.yml`):

```
internet ──443/80──> Caddy (HTTPS, Let's Encrypt) ──> nginx (map + rate limits) ──> API ──> Postgres
                                                                                    └──> Groq (agent questions only)
```

- **On AWS (EC2, one t3.small):** the map website, the API (search, graph, impact, ordering, agent loop), Postgres + pgvector, and the CodeRankEmbed model for meaning search.
- **Not on AWS:** the agent's language model. It runs on Groq's free tier (`gpt-oss-120b`), because Qwen3 4B through Ollama needs more memory than a 2 GB instance has.
- **Reachable from the internet:** ports 80 and 443 only. Postgres and the API have no host ports at all. There is no SSH; shell access is SSM Session Manager.
- **Served code:** Prettier at `519ce94` (public), the commit the evaluation used. Never point this at private code: the API returns the source it indexed.
- **Rate limits (nginx):** 10 requests per second per visitor for the API; agent questions 2 per minute per visitor and about 1 per minute across all visitors, so the free Groq allowance isn't drained by one person.

Everything AWS creates is in one CloudFormation stack (`deploy/aws.yml`), so one command deletes it all.

## Cost

| Item | Approx. per month |
|---|---|
| t3.small, running all month | $15 to $16 |
| 20 GB gp3 disk | $1.60 to $1.80 |
| Public IPv4 address | $3.65 |
| SSM, OIDC, Budgets, under 100 GB out | $0 |
| **Total** | **about $20 to $22** |

On an AWS **Free plan** account these come out of the sign-up credits ($100, up to $200), and AWS does not charge the card: the account closes after 6 months or when the credits run out, whichever is first. Do not upgrade to the Paid plan if you want to stay at $0; the site then goes offline when the free plan ends. The budget counts cost after credits, so it alerts only on real charges. Check the [AWS Pricing Calculator](https://calculator.aws/) for your region. CPU credits are set to `standard`, so a busy CPU slows down instead of adding charges. Groq's free tier costs nothing.

## One-time setup

Needs the [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) signed in (`aws configure sso` or `aws login`), and Git Bash on Windows. The region defaults to `ap-south-1` (Mumbai); set `AWS_REGION` to change it.

1. **Billing alarm first:** `deploy/deploy.sh budget you@example.com` (a $1/month budget that emails at 80% of actual spend and 100% of forecast, so any real charge shows up at once). Confirm the email AWS sends.
2. **Groq key:** create a key at [console.groq.com](https://console.groq.com/keys), then `deploy/deploy.sh groq-key` (asks for it with input hidden and stores it encrypted in SSM Parameter Store as `/cartograph/groq-api-key`). It is never in the repo or the template.
3. **Push** the commit with `deploy/` to `main`: the instance clones the public repo on first boot.
4. **Create the stack:** `deploy/deploy.sh up`. It prints the URL (`https://<ip-with-dashes>.sslip.io`). First boot installs Docker, builds the images, clones Prettier, indexes and embeds it: allow 20 to 40 minutes before the URL answers. If the account already has the GitHub OIDC provider, use `OIDC=false deploy/deploy.sh up`.
5. **GitHub Actions (optional):** add the four repo variables `up` printed (`AWS_DEPLOY_ROLE`, `AWS_INSTANCE_ID`, `AWS_REDEPLOY_DOCUMENT`, `AWS_REGION`) under Settings, Secrets and variables, Actions, Variables. They are identifiers, not secrets.

## Day to day

| Command | What it does |
|---|---|
| `deploy/deploy.sh status` | Instance type, state and URL |
| `deploy/deploy.sh stop` | Stops the instance. Compute charges stop; disk and IP (about $5/month) remain |
| `deploy/deploy.sh start` | Starts it again; the containers come back by themselves |
| `deploy/deploy.sh teardown` | Deletes the whole stack (instance, disk, IP, roles). Charges go to $0. The budget and the Groq parameter stay (both free) |
| `deploy/deploy.sh up` | Applies changes to `deploy/aws.yml` |

**Redeploys:** with the repo variables set, every push to `main` that passes CI runs a `deploy` job. GitHub's OIDC token is exchanged for a role that can do one thing: run `deploy/redeploy.sh` on this instance through SSM (no AWS keys stored in GitHub). The script pulls `main` and runs `docker compose up -d --build`. If the instance is stopped, the job fails; start it and re-run the job.

**A shell on the instance:** `aws ssm start-session --target <InstanceId>` (needs the [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html)). Logs: `sudo docker compose -f docker-compose.yml -f deploy/docker-compose.aws.yml logs -f api` in `/opt/cartograph`.

## Checking it is locked down

- `aws ec2 describe-security-groups --filters Name=group-name,Values='cartograph-WebSecurityGroup*' --query 'SecurityGroups[0].IpPermissions[].FromPort'` should print only 80 and 443.
- From any machine: `Test-NetConnection <public-ip> -Port 5432` (PowerShell) or `nc -zv -w 5 <public-ip> 5432` should fail.
- On the instance, `sudo docker ps` shows host ports only for Caddy.

## Using a real domain later

Point an A record at the public IP, change `SITE_HOST` in `/etc/cartograph.env` on the instance, and re-run `/opt/cartograph/deploy/redeploy.sh`. Caddy fetches the new certificate itself.
