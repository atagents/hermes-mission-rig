# Security Notes

- Run containers as non-root.
- Drop all Linux capabilities unless explicitly required.
- Keep filesystem read-only where possible.
- Expose only required ports.
- Validate environment variables before use.
