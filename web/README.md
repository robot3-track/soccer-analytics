# Soccer Analytics — Web (Vercel)

Next.js dashboard for the soccer analytics project. Deploy the **frontend** on Vercel; run the **Python/YOLO backend** separately (local, Railway, Render, etc.).

## Quick deploy to Vercel

1. Push this repo to GitHub.
2. In [Vercel](https://vercel.com/new), import the repository.
3. Set **Root Directory** to `web`.
4. Add environment variable (optional):
   - `NEXT_PUBLIC_API_URL` = `https://your-backend.example.com`
5. Deploy.

Without `NEXT_PUBLIC_API_URL`, the app runs in **demo mode** with sample match data.

## Local development

```bash
cd web
cp .env.example .env.local
npm install
npm run dev
```

Open http://localhost:3000

## Backend (not on Vercel)

The ML pipeline (`soccer_analytics/soccer_analytics/backend/`) needs GPU/CPU and large dependencies. It does **not** run on Vercel serverless.

```bash
cd soccer_analytics/soccer_analytics/backend
pip install -r requirements.txt
uvicorn server:app --host 0.0.0.0 --port 8000
```

Point `NEXT_PUBLIC_API_URL` at that server. Enable CORS is already `*` in `server.py`.

## Project layout

| Path | Role |
|------|------|
| `web/` | Next.js app (Vercel) |
| `soccer_analytics/.../backend/` | FastAPI + YOLO API |
| `soccer_analytics/.../flutter_app/` | Mobile app (separate) |
