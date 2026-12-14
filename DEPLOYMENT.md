# Deployment guide

How to put the game online, check what is live, and undo a bad deploy (#94). Everything here works from the GitHub website. You do not need to log in to the VPS.

## What runs where

| Part | Address | Workflow | When it updates |
|---|---|---|---|
| Game server | `wss://cs778.gaoharry.com/ws`, health check at https://cs778.gaoharry.com/health | [Deploy server](.github/workflows/deploy-server.yml) | After each merge to `main` that changes `server/`, a workspace manifest, the root lockfile or the deploy workflow |
| Latest web build | https://cs778.gaoharry.com/dev/ | [Deploy web](.github/workflows/deploy-web.yml), target `dev` | After each merge to `main` that changes `client/` |
| Demo web build | https://cs778.gaoharry.com/play/ | Deploy web, target `play` | Only when someone runs it by hand |

- There is one game server. `/dev` and `/play` both connect to it.
- Changes to shared specs alone do not trigger either deploy.
- Every server deploy restarts the server, which ends any match in progress. If you can, wait until a playtest or the demo is over before you merge server changes.

## After you merge

Your merge deploys itself. Check that it worked:

1. Open the **Actions** tab. A run named after your merge appears within a minute. A server deploy takes under a minute, a web deploy about two minutes.
2. Wait for the run to turn green. If it turns red, see [When a deploy fails](#when-a-deploy-fails).
3. For a web deploy, open https://cs778.gaoharry.com/dev/version.txt. It shows the commit hash of your merge: the first seven characters match the commit in "merged commit … into main" on your PR. For a server deploy, the green run is the check, because its last step calls `/health` through Caddy.
4. Reload the game page. Players who already have it open keep the old build until they reload. If your PR changes both `server/` and `client/`, the new server is live about a minute before the new web build.

## Deploy by hand

Use this to deploy again after a problem, to publish the demo, or to try a branch on the live site.

1. Open **Actions** and pick **Deploy server** or **Deploy web** in the list on the left.
2. Click **Run workflow** on the right.
3. Under **Use workflow from**, pick what to deploy: `main`, another branch, or a tag (on the **Tags** tab).
4. For Deploy web, choose the target: `dev` or `play`.
5. Click the green **Run workflow** button, then follow the run as in [After you merge](#after-you-merge).

A branch you deploy by hand replaces the live server, or `/dev`, for everyone until the next deploy. Tell the team before you do it, and deploy `main` again when you are done.

### Publish the demo to /play

1. Run **Deploy web** by hand as above. Pick the demo tag, for example `v0.2-demo` (#134), or `main`, and choose `play`.
2. Open https://cs778.gaoharry.com/play/version.txt and check that it shows the commit you picked.

`/play` stays on that build, but the server keeps following `main`. If a later server change breaks the demo build, publish `/play` again from a newer commit.

## Check what is live

| Part | How |
|---|---|
| Web builds | https://cs778.gaoharry.com/dev/version.txt and https://cs778.gaoharry.com/play/version.txt show the commit each one was built from. |
| Game server | The newest green **Deploy server** run shows the branch and commit it deployed. https://cs778.gaoharry.com/health returns `{"status":"ok"}` while the server is up. |

To open a commit from its hash, go to `https://github.com/CS778-LY-2026-Consulting-Challenge/Keystone_Project/commit/<hash>`.

## Roll back

If a deploy breaks the game, do both steps:

1. **Put the last good build back.** In **Actions**, pick the workflow, open the last green run before the bad one, and click **Re-run all jobs** at the top right. A re-run deploys the same commit it deployed the first time. It takes a few minutes and needs no review.
2. **Undo the change in `main`.** Open the merged PR and click **Revert**. GitHub opens a new PR that undoes it. Get it reviewed and merge it. Until then, the next merge that changes the same folder deploys the broken change again.

## When a deploy fails

Open the red run and click the red step to see its log. "Re-run" below means **Re-run jobs → Re-run failed jobs** at the top of the run.

| Red step | What happened | What to do |
|---|---|---|
| Run the server tests | Installing dependencies or running a test failed. Nothing was deployed. | From the repository root, run `npm ci` and `npm test --workspace=server`, then fix it in a PR. |
| Rebuild and restart the server | The new image did not build, and the old server is still running. Or, if the log says `unhealthy`, the new server started but fails its health check, and the server is down. The server's last 50 log lines are under the error. | If the server is down, [roll back](#roll-back) now. Then fix it in a new PR. |
| Export the web build | Godot could not import or export the project, for example because a file is missing. Nothing was published. | Look for `ERROR` lines in the log. Try **Project > Export > Web** on your machine and fix it in a new PR. |
| Download Godot, Compress the build | Usually a download or network problem. Nothing was published. | Re-run. |
| Set up SSH to the VPS, Copy the server build files to the VPS, Copy the build to the VPS | GitHub could not reach the VPS. | If https://cs778.gaoharry.com/health answers, re-run. If not, see [The VPS](#the-vps). |
| Check the server through Caddy, Check the build through Caddy | The deploy finished, but the site does not answer as expected. | Re-run once. If it fails again, see [The VPS](#the-vps). |

## The VPS

You only need the VPS when the steps above do not help. The team's SSH accounts, the IP address and how to log in are in [this comment on #91](https://github.com/CS778-LY-2026-Consulting-Challenge/Keystone_Project/issues/91#issuecomment-7293399904). Log in with the IP address, because the domain goes through Cloudflare, which does not pass SSH.

```sh
cd /srv/keystone
docker compose -f server/compose.yaml ps               # is the server up and healthy?
docker compose -f server/compose.yaml logs --tail 100  # its last log lines
docker compose -f server/compose.yaml restart          # restart it
docker inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' keystone-server  # the commit it runs
```

- [prepare-build.sh](server/prepare-build.sh) selects the server source, Docker and Compose files, root lockfile and npm manifests for both the PR image check and deployment. The deploy copies them to `/srv/keystone`. Compose builds from that directory and mounts the existing `keystone_event-log` volume at `/app/data` for match logs and ghost settings. Do not edit files in `/srv/keystone` or `/srv/keystone-web`. The next deploy replaces them.
- If a rollback restores a build from before the workspace migration, its Compose file is at `/srv/keystone/compose.yaml`. Run the Compose commands from `/srv/keystone` without `-f server/compose.yaml` for that build.
- The admin token and optional `ADMIN_GITHUB_*` login configuration are in `/srv/keystone.env`, outside `/srv/keystone`, so deploys and rollbacks leave them alone. Preserve existing entries when updating the file. [server/ADMIN.md](server/ADMIN.md#github-sign-in) explains the GitHub OAuth App, approved user IDs and token fallback.
- Ask HuiyuGao26 before you change anything in `/srv/caddy`. A broken Caddy config takes the whole site offline.

Both workflows log in to the VPS as the `deploy` user with three repository secrets, in **Settings → Secrets and variables → Actions**: `DEPLOY_HOST`, `DEPLOY_SSH_KEY` and `DEPLOY_KNOWN_HOSTS`. The comments at the top of [deploy-server.yml](.github/workflows/deploy-server.yml) say what each one holds. They only need to change if the VPS moves to a new address or the deploy key is replaced.
