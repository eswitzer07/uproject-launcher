# Model Capabilities & Role Routing

Single source of truth for selecting models across workflows and skills.

> **Always cross-check live availability:** Run `orchestrator_capabilities` before delegating. If a preferred model is disabled, unauthenticated, or rate-limited, fall through to the next enabled model in the role's ranked order—never silently switch accounts or invent unavailable IDs.
> **Machine-local overrides:** If `~/.t3/models.local.md` exists on the current machine, read it too for temporary rate-limit notes or local provider preferences (kept out of version control).

---

## 1. Active Model Profiles

| Model | Provider / ID | Default Effort | Strengths | Weaknesses / Watch-Outs |
| :--- | :--- | :--- | :--- | :--- |
| **Claude Opus 5.6** | `claudeAgent` / `claude-opus-5-6` | `max` or `high` | Best-in-class creative direction, game feel critique, UX/copy craft, scope cuts, and architectural judgment. | May be disabled or quota-limited on some setups; slower on bulk edits. |
| **GPT-6.3 Astra** | `codex` / `gpt-6.3-astra` | `persistent` (builds) / `high` (design/review) | Elite long-horizon implementation, complex C++/UE5 debugging, multi-file refactors, and disciplined test execution. | Can over-engineer design specs if not kept to a Design-Only boundary; subject to Codex usage limits. |
| **Gemini Neon** | `antigravity` / `gemini-4-neon` | `high` (or `xhigh`) | Best native multimodal video, audio, and frame-by-frame motion analysis; strong all-round orchestrator and design author; native `image-generator` access. | Avoid cold-start self-delegation when already active as orchestrator—author directly in-context instead. |
| **Claude Opus 5.5** | `antigravity` / `claude-opus-5-5` | `high` | Strong creative/UX reviewer and design critic when `claudeAgent` / Opus 5.6 is unavailable. | Slightly older generation than Opus 5.6. |
| **Gemini Carbon** | `antigravity` / `gemini-4-carbon` | `high` | Sharp systems/invariants thinker; good secondary Design Council seat when other providers are unavailable. | Same provider family as Gemini Neon; prefer distinct providers when available. |
| **Grok 4.7** | `grok` / `grok-4.7` | `high` | Distinct provider perspective for multi-model Council critiques; direct, skeptical feedback. | Requires active Grok Build credit balance (`402` if exhausted). |
| **Nano Banana (`image-generator`)** | Antigravity native subagent (`image-generator`) | Default | Fast, crisp UI mockups, material reference sheets, and visual targets. | Outputs `.jpg` to artifact directory; convert/copy to target `.png` if needed. |

---

## 2. Role -> Ranked Routing Order

| Role | Ranked Order (pick first enabled) | Notes |
| :--- | :--- | :--- |
| **Video, Audio & Motion Review** | 1. **Gemini Neon** (`antigravity`) | Mandatory for video/audio transcription and frame-by-frame motion inspection. |
| **Creative Direction & Game Design** | 1. **Claude Opus 5.6** → 2. **GPT-6.3 Astra** → 3. **Gemini Neon** *(in-context if already orchestrator)* | Keep design docs Design-Only (no C++ plumbing or pixel tables). |
| **Deep Implementation & Integration** | 1. **GPT-6.3 Astra** (`persistent`) → 2. **Claude Opus 5.6** → 3. **Gemini Neon** (`high`/`xhigh`) | One writer per system; parent owns integration and playable verification. |
| **Independent Review / Design Council** | 2–3 distinct enabled models at `high` (prefer distinct providers: **Opus 5.6**, **Astra 6.3**, **Neon**, **Grok 4.7**, **Opus 5.5**, **Carbon**) | Read-only. Opposite model from builder for post-playable review; 2 reviewers, 1 round max for Design Council. |
| **Concept Art / UI Mockups** | 1. Antigravity **`image-generator`** → 2. Codex `imagegen` | Use selectively (1–2 mockups max) only where visual direction is ambiguous. |
