---
title: Host seats for other people
description: Run one isolated Nod server for each person on hosts you operate, behind one shared HTTPS proxy.
sidebar:
  order: 7
---

Each Nod server has one assistant and one owner. To host Nod for several people, run one server for each person. This page calls each server a seat.

The scripts in `deployment/managed/` add a seat from a prebuilt bundle and back up every seat on a host. They call the [self-hosting stack](/deploy/self-host/)'s own setup, install, and backup commands, so each seat stays a standard installation.

:::caution[Check the limits first]
Nod has no shared accounts, single sign-on, roles, or admin console. A seat's access token grants full access to that person's assistant and connected accounts. Read the [security review](/trust/security-review/) before you host Nod for anyone else.
:::

## Plan your hosts

- Use a separate host for each organization you serve. Seats on one host share its Docker Engine, and each seat's server holds a restricted connection to it.
- Allow two CPU cores, 8 GB of memory, and 50 GB of disk for each seat. This is a starting size, not a measured minimum.
- Give each seat its own DNS name that points at the host, such as `jane.nod.example.com`.
- Give each seat its own loopback port from 1024 to 65535.
- Run one HTTPS reverse proxy on the host. The bundled HTTPS profile serves one installation only, so seats use [your own proxy](/deploy/self-host/#use-an-existing-proxy).

Keep the bundle, the settings file, the seats, and the backups in private folders outside this repository.

## Build a bundle

Each seat installs from a server bundle and its `.sha256` file. Build the bundle from the commit you reviewed, on a computer with Docker, Node.js 24.21 and pnpm. Use the same architecture as your hosts.

```sh title="Clean checkout of the repository"
pnpm install --frozen-lockfile
revision=$(git rev-parse HEAD)
docker build --file deployment/self-host/Dockerfile --tag "nod-server:$revision" --label "org.opencontainers.image.revision=$revision" .
docker build --file Dockerfile.browser --tag "nod-browser:$revision" --label "org.opencontainers.image.revision=$revision" .
docker build --file Dockerfile.workspace --tag "nod-workspace:$revision" --label "org.opencontainers.image.revision=$revision" .
NOD_IMAGE_TAG=$revision node deployment/self-host/bundle.mjs .local/server-bundles
```

The last command refuses images built from another commit. It writes `nod-server-linux-<architecture>-<commit>.tar.gz` and its checksum file to `.local/server-bundles`. Copy both files to the host and keep them with your backups.

## Write the settings file

Copy `deployment/managed/managed-settings.example` to a private file on the host. Every seat you add receives these settings.

| Setting in the example                                            | Effect                                      |
| ----------------------------------------------------------------- | ------------------------------------------- |
| `NOD_ANALYTICS_ENABLED=false`                                     | Sends no usage data.                        |
| `NOD_FEEDBACK_ENABLED=false`                                      | Turns off **Report bug** submissions.       |
| `NOD_ONBOARDING_EMAIL_URL=`                                       | Turns off email signup during onboarding.   |
| `NOD_TRACES_URL=`                                                 | Turns off conversation traces for everyone. |
| `NOD_TRUST_MODEL=selected`                                        | Checks actions with the selected model.     |
| `NOD_SERVER_MEMORY`, `NOD_BROWSER_MEMORY`, `NOD_WORKSPACE_MEMORY` | Set each container's memory limit.          |

Add the settings your service needs:

- **Model:** set `LLM_PROVIDER`, `LLM_MODEL`, and the provider's key. See [Models](/deploy/configuration/#models). These choose the first model. The owner can still add connections and select another model in the app.
- **Usage records:** set `OTEL_EXPORTER_OTLP_ENDPOINT` to a collector the server container can reach. See [OpenTelemetry](/deploy/configuration/#opentelemetry).
- **Your own feedback collector:** see [Analytics and feedback](/deploy/configuration/#analytics-and-feedback).

Write one `NAME=value` setting on each line. The file accepts no comments, `export` prefixes, or repeated names. A model key in this file is copied into each seat's `.env`, so restrict who can read both.

`provision.sh` sets these names for each seat and refuses them in the settings file: `COMPOSE_PROJECT_NAME`, `PORT`, `NOD_BIND_ADDRESS`, `NOD_PUBLIC_URL`, `NOD_AUTH_TOKEN`, `NOD_VAULT_KEY`, `NOD_POSTGRES_PASSWORD`, `NOD_ENV_FILE`, `NOD_PRIVACY_NOTICE_FILE`, and `DATABASE_URL`.

These settings do not change app connections. Catalog apps still use the [configured connection service](/deploy/configuration/#apps-and-composio), which n8n hosts by default. Tell the people you host where their data goes. See [Your data and privacy](/trust/privacy/).

## Add a seat

Run `provision.sh` with absolute paths. The privacy notice is optional.

```sh title="Host"
sh /srv/nod/repository/deployment/managed/provision.sh \
  /srv/nod/bundles/nod-server-linux-amd64-<commit>.tar.gz \
  /srv/nod/seats \
  acme-jane \
  jane.nod.example.com \
  4311 \
  /srv/nod/managed-settings \
  /srv/nod/privacy-notice.md
```

| Argument       | What to pass                                                                                 |
| -------------- | -------------------------------------------------------------------------------------------- |
| Bundle         | The `.tar.gz` bundle. Its `.sha256` file must sit beside it.                                 |
| Seats folder   | The folder that holds one subfolder for each seat.                                           |
| Seat ID        | Up to 40 lowercase letters, digits, or hyphens. The Compose project becomes `nod-<seat-id>`. |
| Public host    | The seat's DNS name, without a scheme, port, or path.                                        |
| Port           | The seat's loopback port.                                                                    |
| Settings file  | Your private copy of the settings file.                                                      |
| Privacy notice | A Markdown file that the seat serves at `/privacy`.                                          |

The command checks the bundle's checksum and unpacks it into `<seats-folder>/<seat-id>`. It generates that seat's access token, Vault key, and database password, then writes your settings, the port, and `https://<public-host>` into the seat's private `.env`. It starts the stack on `127.0.0.1` and stores the privacy notice in the seat's data volume.

It refuses a seat ID, port, or public host that another seat in the folder already uses. It never prints a secret.

If the command fails before the stack starts, it removes the new seat folder. If it fails later, it keeps the seat and its keys and names the folder. Correct the cause, then run `sh install.sh` from that folder.

## Route the seat through your proxy

The command prints a site block for [Caddy](https://caddyserver.com/). Add it to the host's Caddyfile and reload the proxy. `deployment/managed/Caddyfile.example` shows two seats.

```text title="Caddyfile"
jane.nod.example.com {
	reverse_proxy 127.0.0.1:4311
}
```

Open inbound TCP 80 and 443 to the proxy only. Keep every seat port on loopback. For another proxy, preserve the public `Host` header and support WebSockets and streaming responses.

## Hand over the seat

1. Open `https://<public-host>` and check that it asks for a token.
2. Read `NOD_AUTH_TOKEN` from the seat's `.env`. Send it to the owner through a channel you both trust, never by plain email or chat.
3. The owner opens the address, enters the token, and connects their own apps. They can also [connect the desktop app](/deploy/self-host/#connect-the-desktop-app) to the seat.

To revoke a token, [rotate access](/deploy/server-operations/#rotate-access) from the seat's folder.

## Back up every seat

```sh title="Host"
sh /srv/nod/repository/deployment/managed/backup-all.sh /srv/nod/seats /srv/nod/backups
```

The command creates a dated folder with one [backup](/deploy/server-operations/#back-up) for each seat. It backs up one seat at a time. Each seat's server, browser, and workspace stop while its data is copied, so schedule the command for a quiet hour.

If a seat's backup fails, the command continues with the other seats, names the failed seats, and exits with an error.

:::danger[Each backup contains that seat's secrets]
A seat's backup includes its `.env` with the access token, Vault key, and database password. Store backups encrypted, copy them off the host, and restrict who can read them.
:::

## Update a seat

Update one seat at a time, from that seat's folder.

1. Check the new bundle's checksum and back up the seat.
2. Stop the seat with `docker compose stop`.
3. Unpack the new bundle over the seat's folder and start it:

   ```sh title="Seat folder"
   tar -xzf /srv/nod/bundles/nod-server-linux-amd64-<new-commit>.tar.gz --strip-components=1
   sh install.sh
   ```

4. Open the seat and check its history, files, and channel status.

The installer keeps the seat's `.env` and data volumes. To change a setting on an existing seat, edit its `.env` and [apply the change](/deploy/configuration/#apply-configuration-changes).

## Restore a seat

Follow [Restore into a fresh installation](/deploy/server-operations/#restore-into-a-fresh-installation) with these choices:

- Unpack the seat's saved bundle into a new, empty seat folder with `tar -xzf <bundle> --strip-components=1`.
- Pass the seat's backup folder and a new project name, such as `nod-acme-jane-2`, to `restore.sh`.
- Stop the original seat before you start the restored one. The restored `.env` keeps the seat's port and public host, so the proxy needs no change.
- Remove the original seat's folder after you have checked the restore. `provision.sh` reads every seat folder to find used ports and hosts.

## Remove a seat

1. Ask the owner to [disconnect their accounts](/connect/apps/#manage-connected-accounts) in **Apps**.
2. Back up the seat if you must keep its data.
3. From the seat's folder, run `docker compose down --volumes`. This deletes the seat's conversations, files, and saved credentials.
4. Delete the seat's folder and remove its site block from the proxy.

## Related resources

- [Host your own server](/deploy/self-host/)
- [Back up and update a server](/deploy/server-operations/)
- [Configuration reference](/deploy/configuration/)
- [Security review](/trust/security-review/)
- [Apps](/connect/apps/)
