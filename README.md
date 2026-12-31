# JagX AI

**by JRILICENSE**

Free AI chat + multi-agent Bot + connectors. Mobile app (Flutter) and website.

## Links

| | |
|--|--|
| Website | https://jagxai.name.ng |
| Backend | https://jagx-ai-v2.onrender.com |
| Health | https://jagx-ai-v2.onrender.com/health |
| Ready | https://jagx-ai-v2.onrender.com/ready |
| APK | [Releases → apk-latest](https://github.com/wantajudeen/jagx-ai-app/releases/tag/apk-latest) |

## App (Flutter)

- Chat with JagX backend + OpenRouter fallback
- **Bot** goals run on the **server** (`POST /jobs`) — keep working after you close the app
- GitHub App OAuth → encrypted server-side token storage and repository-scoped API
- Sandbox client: run code; GitHub workspace browses files and commits approved edits through the JagX backend

### Build APK

GitHub → **Actions** → **Build Flutter Android APK** → Run workflow  
Or push to `main` (workflow auto-runs). Download **JagX-AI.apk** from the release.

Secrets used: `SUPABASE_URL`, `SUPABASE_ANON_KEY`, optional `OPENROUTER_API_KEY`, `JAGX_API_KEY`.

## Website

Static site (`index.html` + `app.js`). Deploy: **Actions → Deploy website**.  
Branding: **JagX by JRILICENSE** · Terms · Privacy.

## Backend features

`/chat` · `/news` · `/geo` · `/weather` · `/mcp/*` · `/vault` · `/code/*` · `/memory` · `/sandbox/*` · `/ready`

## Run JagX AI locally with V2

The V2 repository is the AI engine and API used by this website and mobile app:
[**Tajudeen001-security/JagX-ai-v2**](https://github.com/Tajudeen001-security/JagX-ai-v2).

### 1. Start the V2 backend

Follow [V2's local development and app integration guide](https://github.com/Tajudeen001-security/JagX-ai-v2/blob/main/docs/jagx-app-integration.md). Clone V2, create a Python virtual environment, install `server/requirements.txt`, copy its root `.env.example` to `.env`, set a strong `JAGX_JWT_SECRET`, and start Ollama (or another OpenAI-compatible local model server). Start FastAPI from the `server` directory:

```bash
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

Check `http://127.0.0.1:8000/api/health` before starting the clients.

### 2. Run this website against your local V2 server

Edit `runtime-config.js` and change `apiBase` to `http://127.0.0.1:8000`. From the root of this repository, serve the static site:

```bash
python -m http.server 5174
```

Open `http://127.0.0.1:5174`. The website keeps its existing Supabase sign-in. For authenticated chat, it sends the Supabase access token to V2, which verifies the session server-side and maps it to a private V2 account. Configure V2's `JAGX_SUPABASE_URL` and `JAGX_SUPABASE_ANON_KEY` to match the app's Supabase Auth project. Use the public anon key only; never use a service-role key.

For production, `runtime-config.js` points to `https://jagx-ai-v2.onrender.com` by default.

### 3. Run the Flutter app against local V2

Copy the existing `.env.example` to `.env` (the `.env` file is git-ignored). Set the API address for your device:

```dotenv
# Android emulator:
JAGX_API_BASE=http://10.0.2.2:8000

# iOS simulator or desktop:
# JAGX_API_BASE=http://127.0.0.1:8000
```

For a physical Android device, use your development computer's LAN IP address instead of `10.0.2.2`, and keep both devices on the same network. Then run:

```bash
flutter pub get
flutter run
```

Signed-in mobile users are authenticated by V2 through their Supabase access token and use the private `/api/chat` route. Signed-out chat uses V2's rate-limited `/api/public-chat` route. The Flutter client stores the V2 conversation ID locally for the signed-in account. Never put server API keys or signing secrets in the Flutter `.env` file.



### Background task status

The mobile Bot screen is designed for server-backed jobs that continue after the app closes. The Flutter client currently attempts to use a `/jobs` API, but the current V2 `server/app/api.py` does not yet expose that route. The queue, durable storage, per-user authorization, pause/resume/cancel controls and push updates must be implemented and tested in V2 before background Bot jobs are considered available. The app deliberately does not silently run a foreground-only substitute when the server queue is unavailable.

## Supabase

See `SUPABASE_SETUP.md` and `supabase_schema.sql` (auth + future jobs/memory tables).


## GitHub App OAuth setup

The GitHub workspace no longer accepts personal access tokens in the browser. Configure the backend variables documented in the JagX AI v2 repository's `.env.example`, create a GitHub App with **Contents: Read and write** and **Metadata: Read**, and install it only on repositories the user selects. The callback must be `https://jagx-ai-v2.onrender.com/github/callback` for the current backend URL. The integration remains unavailable until the App credentials, encryption key, and persistent token database are configured on the backend host and end-to-end tests pass.
