# Memory use on 4 GB

Measured on 2026-12-17 every 30 seconds on a test VM with 3.8 GiB, while the job tests ran, including two test restores next to the live database.

- Least memory available: 2739 MiB.
- Idle: Wiki.js 168 MiB, Postgres 97 MiB, nginx 4 MiB.
- Not measured: a wiki with many pages or users, and page writes over MCP.
