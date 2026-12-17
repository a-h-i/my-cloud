# Wiki settings

These live in the wiki's database, so a restore brings them back. Set them once, right after the first login, in the administration area:

1. Trust `X-Forwarded-*` headers: on, because nginx sits in front.
2. Self-registration: off.
3. The Guests group: no access to read pages.
4. Two-factor login: required for every group.
5. API, personal access tokens and MCP: on. MCP tools that delete things or change files: off.
6. A normal account for daily use and for AI assistants, instead of the administrator.

Then check in a private window that the home page shows only the login, and that a page's address and `/_mcp` reveal nothing.
