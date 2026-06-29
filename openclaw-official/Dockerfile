FROM ghcr.io/openclaw/openclaw:2026.6.9

USER root

RUN apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates curl gnupg && \
    install -m 0755 -d /etc/apt/keyrings && \
    curl -fsSL https://download.docker.com/linux/debian/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg && \
    chmod a+r /etc/apt/keyrings/docker.gpg && \
    printf 'deb [arch=%s signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian bookworm stable\n' \
    "$(dpkg --print-architecture)" > /etc/apt/sources.list.d/docker.list && \
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
    | dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg && \
    printf 'deb [arch=%s signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main\n' \
    "$(dpkg --print-architecture)" > /etc/apt/sources.list.d/github-cli.list && \
    apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    docker-ce-cli docker-compose-plugin \
    jq ffmpeg tmux ripgrep gh && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

RUN npm install -g clawhub @steipete/summarize @clawdbot/lobster

# Make repo-defined skills available to subagents under the same /app/skills path
# exposed by OpenClaw's native skill prompt snapshots.
COPY workspace/skills/ /app/skills/
COPY workspace-experiment/skills/ /app/skills/

USER node
