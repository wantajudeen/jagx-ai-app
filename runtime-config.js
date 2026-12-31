/* JagX AI runtime configuration.
 *
 * This file is intentionally separate from core.js so developers can switch
 * between the hosted V2 API and a local V2 server without editing app logic.
 *
 * Local browser development example:
 *   apiBase: "http://127.0.0.1:8000"
 *
 * Android emulator example is only for the Flutter .env file:
 *   JAGX_API_BASE=http://10.0.2.2:8000
 */
window.JAGX_CONFIG = Object.assign({
  apiBase: "https://jagx-ai-v2.onrender.com"
}, window.JAGX_CONFIG || {});
