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
