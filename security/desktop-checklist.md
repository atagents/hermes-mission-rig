# Desktop Security Checklist

Use this checklist if the project stays on the Desktop in the Ubuntu VM.

## Folder permissions

```bash
chmod 700 ~/projects/hermes-mission-control
chmod 600 ~/projects/hermes-mission-control/openclaw-official/.env
```

## Safe layout

- Keep all project files under one project root (e.g. `~/projects/hermes-mission-control`)
- Keep each engine's clone (e.g. `openclaw/`, `agent-zero/`) separate from this repo
- Keep secrets only in `.env`
- Keep `.env.example` for placeholders only

## Docker safety

- Run containers as non-root
- Drop all unnecessary capabilities
- Do not mount the whole Desktop into containers
- Expose only required ports

## Good practice

- Use separate containers for experimental and worker roles
- Keep backups outside the project folder
- Review files before adding secrets or APIs
