# Deploying to the Hetzner VPS

Prod (`main`) and dev (`dev`) run as two containers on one Hetzner server, behind Caddy, which handles HTTPS. This replaces the two Render services in `render.yaml` (about $14/month) with one server (about $5/month). `render.yaml` stays until the cutover below is finished.

| File | What it does |
| --- | --- |
| `docker-compose.yml` | The three containers: `api` (prod), `api-dev` (dev), `caddy`. |
| `caddy/Caddyfile` | `api.tektonxlabs.com` goes to prod, `api-dev.tektonxlabs.com` goes to dev. |
| `../.github/workflows/deploy.yml` | On push to `main` or `dev`: builds the image, pushes it to GitHub's registry (ghcr.io), copies the two files above to the server, restarts that one service, and fails if it does not come up healthy. |

The database, mail and Cloudinary stay where they are; only the API process moves. Generated certificates are written to `/app/uploads`, which is a Docker volume on the server so they survive deploys (on Render they were wiped on every deploy).

## One-time server setup

1. **Create the server.** In Hetzner Cloud: Ubuntu 24.04, type CX22 (2 vCPU, 4 GB), any EU location. Add your SSH public key during creation. Enabling backups adds 20% to the price and is worth it.

2. **Prepare it.** SSH in as root and run:

   ```bash
   apt update && apt -y upgrade
   apt -y install ufw fail2ban unattended-upgrades
   curl -fsSL https://get.docker.com | sh
   adduser --disabled-password --gecos "" deploy
   usermod -aG docker deploy
   mkdir -p /home/deploy/.ssh && cp ~/.ssh/authorized_keys /home/deploy/.ssh/
   chown -R deploy:deploy /home/deploy/.ssh
   mkdir -p /opt/tektonx/caddy && chown -R deploy:deploy /opt/tektonx
   ufw allow OpenSSH && ufw allow 80 && ufw allow 443 && ufw --force enable
   sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config && systemctl restart ssh
   ```

3. **A key for GitHub Actions.** On your own machine:

   ```bash
   ssh-keygen -t ed25519 -f ~/.ssh/tektonx_deploy -N "" -C github-actions
   ```

   Append `~/.ssh/tektonx_deploy.pub` to `/home/deploy/.ssh/authorized_keys` on the server. The private key goes into GitHub in step 5.

4. **Secrets on the server.** Create `/opt/tektonx/prod.env` and `/opt/tektonx/dev.env` as the `deploy` user, using the same values each Render service has now (Render dashboard, service, Environment). The keys are the ones in `.env.example`. `NODE_ENV` and `PORT` are set by the compose file, so leave them out. `FRONTEND_URL` is a comma-separated list of allowed origins, so include every frontend address that calls this API. Then `chmod 600 /opt/tektonx/*.env`. These files never go in git.

5. **GitHub settings** (repo, Settings, Secrets and variables, Actions):
   - Secret `VPS_SSH_KEY`: the full contents of `~/.ssh/tektonx_deploy`.
   - Variable `VPS_HOST`: the server's IPv4 address. The workflow skips itself until this exists.

6. **DNS.** At the registrar for tektonxlabs.com, add A records for `api` and `api-dev` pointing at the server's IP. Caddy requests the certificates on its own once these resolve.

## Cutover from Render

Do dev first, then prod.

1. Run the workflow on `dev` (push to `dev`, or Actions, Deploy, Run workflow). Check `https://api-dev.tektonxlabs.com/api/v1/health` returns `status: ok`.
2. In Vercel, set `VITE_API_URL` for the preview/dev environment to `https://api-dev.tektonxlabs.com/api/v1`, redeploy, and click through the app.
3. Repeat for `main` and the production `VITE_API_URL` (`https://api.tektonxlabs.com/api/v1`).
4. Suspend the Render prod service the same day. Both copies run the Monday 09:00 (Lagos) weekly-digest cron, so if both are up on a Monday morning every mentee gets the email twice.
5. After a few quiet days, delete both Render services and `render.yaml`.

## Day to day

Deploys need nothing from you: push to `dev` or `main`. On the server (`ssh deploy@<ip>`, then `cd /opt/tektonx`):

```bash
docker compose ps                    # what is running and whether it is healthy
docker compose logs -f --tail 100 api
docker compose restart api-dev       # after editing dev.env
```

To roll prod back, every build is also tagged with its commit (`main-<sha>`, listed under the repo's Packages):

```bash
docker pull ghcr.io/victor-onu/tektonx-backend:main-<sha>
docker tag ghcr.io/victor-onu/tektonx-backend:main-<sha> ghcr.io/victor-onu/tektonx-backend:main
docker compose up -d --no-deps api
```

The next push to `main` replaces it, so revert the bad commit too.

The image is private on ghcr.io. Each deploy logs in with that run's temporary token and logs out again, so the server stores no registry password. The flip side: a manual `docker compose pull` on the server needs `docker login ghcr.io` first with a personal access token that has `read:packages`.
