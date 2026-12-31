# JagX AI Autonomous Mobile — Android architecture

## Product goal

JagX AI can help a user complete phone tasks through explicit, understandable permissions. It is not a hidden remote-control service and it must not promise unrestricted control of every third-party app.

## Android implementation layers

1. **Native Android capability bridge (Kotlin + Flutter MethodChannel).** Expose narrow, typed capabilities to Flutter: open an app/deep link, share/export content, select files, read contacts after runtime consent, open the dialer, request a call after confirmation, and query installed-app availability where Android permits it.
2. **User-authorized task runner.** Convert a natural-language request into a deterministic plan with named steps, a preview, and an approval boundary. The user can pause, cancel, or revoke a capability at any time.
3. **Official service connectors.** Use supported provider APIs and OAuth scopes for messaging, social publishing, email, calendar and media workflows. WhatsApp Business messaging must use the official WhatsApp Business Platform where applicable; never scrape private app databases or bypass login/anti-bot protections.
4. **V2 orchestration backend.** Keep planning, model routing, tool schemas, task state, audit records, quotas and policy decisions on JagX AI V2. The Android app sends short-lived user-scoped requests; it never receives provider API keys or the backend signing secret.
5. **Verification and recovery.** Each action reports planned, awaiting_user, running, succeeded, failed or cancelled. Verify outcomes from the target API/OS result rather than assuming a tap succeeded.

## Permission and approval matrix

| Capability | Implementation | User boundary |
|---|---|---|
| Open another app | Android package launch intent / verified deep link | User asks for the action |
| Share text, images or video | Android Sharesheet / content URI | User chooses the destination app and confirms sending |
| Contacts | Contacts Provider with runtime permission | Explain purpose; request only when feature is used |
| Place a phone call | ACTION_DIAL by default | User taps Call in the dialer; direct calling requires additional permission and a clear confirmation |
| Read notifications | Notification Listener only if separately enabled | Explain which notifications are read and why; allow per-app filtering |
| Screen interaction | Do not ship broad autonomous AccessibilityService control for a general-purpose AI assistant | Google Play restricts general-purpose autonomous AccessibilityService agents; only use a narrowly scoped, policy-compliant implementation |
| WhatsApp messages | Official WhatsApp Business Platform / supported share or deep-link flow | OAuth/business permissions and user confirmation; no private app scraping |
| TikTok publishing/editing | Official APIs where eligible; otherwise export media and open TikTok/share sheet | User reviews and confirms final post |
| Downloads and files | Android Storage Access Framework / Photo Picker | User selects the files or grants scoped access |

## Safety defaults

- No sending, publishing, purchasing, deleting, calling, or sharing without a user-visible review and confirmation.
- Require a second confirmation for public posts, messages to new recipients, calls, financial actions, and bulk operations.
- Never infer consent to access one app from permission to access another.
- Do not collect passwords, OTPs, private keys, or screen contents unrelated to the active task.
- Treat screen text, messages, web pages, documents and model-generated tool arguments as untrusted input.
- Bind every task and connector credential to the authenticated user; enforce server-side ownership on every request.
- Keep a local action history with a clear undo/cancel path where technically possible.
- Use short-lived OAuth tokens, encrypted storage, least-privilege scopes, rate limits and audit logs.

## Google Play policy gate

JagX AI is a general-purpose assistant, not a disability-specific accessibility tool. Google Play's AccessibilityService policy says general-purpose assistants may not use the API to autonomously initiate, plan and execute actions. Do not declare isAccessibilityTool=true unless the product's primary purpose genuinely qualifies as an accessibility service for users with disabilities. Before release, complete the applicable disclosure and permission declaration requirements. Prefer Android intents, user-mediated shares, official APIs and deterministic user-defined routines.

## NVIDIA NIM / Nemotron

V2 already has NVIDIA provider slots. Keep the NVIDIA API key on the V2 server only. The mobile app must never contain it. Hosted NVIDIA endpoints are optional and subject to per-model availability, rate limits and terms; local Ollama/llama.cpp remains a separate path for users who want to run models locally.


## Background execution decision (approved)

The product requirement is confirmed: users want tasks to continue after leaving JagX AI. Implement this as two distinct execution modes, never as one misleading "always-on" promise.

### A. Cloud jobs (long-running AI work)
- Planning, research, code generation, media processing and connector workflows run on JagX AI V2, not inside the Flutter screen.
- Persist each job and each step in durable storage; a process restart must not erase it.
- Bind ownership to the authenticated Supabase/V2 identity. Do not trust a client-generated `user_id` as authentication.
- Provide authenticated create, list, detail, pause, resume and cancel operations. Enforce ownership on every operation.
- The app may close; the server continues independently. On reopen, the app restores jobs and subscribes/polls for status.
- Use push notifications for meaningful transitions (started, needs approval, completed, failed), not constant noisy progress updates.
- A cloud job must never claim it can operate the user's phone while the phone app is closed.

### B. On-device actions (phone capabilities)
- Use Android foreground service only for user-visible, ongoing work that qualifies under Android's current foreground-service types and policies. Show a persistent notification with task name and Stop action.
- Use WorkManager for deferrable, retryable work (such as syncing task status); periodic work is not an instant or continuous execution guarantee.
- If a task needs another app's UI, the app must open that app or present an Android Sharesheet/deep link. JagX cannot silently manipulate arbitrary third-party app screens while closed.
- Ask for explicit confirmation immediately before sending, publishing, calling, deleting, or sharing. Keep approval state server-side and expire stale approvals.
- Stop/cancel must be available both in the notification and inside JagX AI. If the OS kills a task, show it as interrupted and offer a safe retry.

### Current implementation status
- JagX AI V2 now exposes authenticated `/api/jobs` create/list/detail/control endpoints and persists jobs in the configured database. The single-process worker executes queued jobs and records progress/result.
- The Flutter Bot client now uses the signed-in Supabase access token, the correct `/api/jobs` routes and server request/response shapes; it has Pause, Resume and Cancel controls.
- The Bot screen no longer silently falls back to an in-process multi-agent run when the server queue is unavailable. It reports that the background service is unavailable instead.
- Backend unit/e2e CI has passed for the current job implementation; the latest end-to-end job-specific test run is still being checked before deployment.
- Production durability requires `JAGX_DATABASE_URL` to point to persistent PostgreSQL. Ephemeral SQLite storage is not sufficient for jobs that must survive host replacement.
- The worker is currently single-process/single-instance. Horizontal scaling requires a shared queue/lease and dedicated worker deployment.
- Pause/cancel take effect between agent events; they cannot interrupt an LLM provider request already in flight.
- The Flutter project currently generates its Android platform folder inside the APK workflow; there is no checked-in native Android manifest or Kotlin host yet. The persistent Android notification/foreground-service bridge remains a separate implementation step.
- Do not display a successful background-task status until the server acknowledges a durable job record.
