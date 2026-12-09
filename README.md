# HOSTM — initial panel scaffold

HOSTM is a starter full-stack hosting panel project, not a production Pterodactyl replacement yet.

## Stack
- Node.js 20+
- Express API + static responsive frontend
- SQLite for users/servers (starter)
- Admin bootstrap through install script

## Development
```bash
npm install
cp .env.example .env
npm run dev
```
Open http://localhost:3000

## Docker
```bash
docker compose up -d --build
```

## Notes
The current version includes a responsive dashboard UI, login, admin page, and server list/demo actions. The server actions are demonstration endpoints only; they do not create/manage real game servers. Do not expose publicly until you add proper session security, CSRF, rate limits, audit logging, secure agent communication, and a real container orchestration backend.
