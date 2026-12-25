---
name: video-feedback
description: >-
  End-to-end game playtest video feedback workflow (Fast Pass ~2-3 min or Full
  Pass ~5-8 min). Trigger whenever the user shares a playtest or review video
  for feedback. Uses `~/.t3/models.md` + `orchestrator_capabilities` for model
  routing, avoids cold-start self-delegation, enforces a Design-Only boundary
  (no C++ crawling in Design Council), runs a single-round 2-reviewer Design
  Council on Full Pass, and uses `goalcreate` to deliver a paste-ready `/goal`
  handoff prompt.
---

# Video Feedback Workflow

Run this streamlined, high-signal pipeline whenever the user shares a playtest
or review video. Pick **Fast Pass** or **Full Pass** based on the video's scope
(or explicit user request) so routine tuning videos stay ~2–3 minutes and major
redesigns stay ~5–8 minutes.

## Model Routing

Read `~/.t3/models.md` (plus `~/.t3/models.local.md` if present) and cross-check
against `orchestrator_capabilities` at the start of the session. Pick the
highest-ranked enabled model for each role:

- **Video, Audio & Motion Review:** Use the top video-capable model from `models.md`.
- **Design Documentation:** Use the top Creative/Game Design model from `models.md`. **No cold-start self-delegation:** if routing falls back to the currently active orchestrator model, author `design-doc.md` directly in-context instead of spawning a fresh copy of yourself.
- **Single-Round Design Council *(Full Pass only)*:** Dispatch 2 distinct read-only reviewers at high reasoning from `models.md`.
- **Concept Art *(Full Pass only, as needed)*:** Use the Concept Art tool from `models.md` for 1–2 targeted mockups only where visuals are ambiguous.

Log which models were used (and any fallback reason) in `INDEX.md`.

## Mode Selection (Fast Pass vs. Full Pass)

| Mode | When to Use | What Runs | Target Time |
| :--- | :--- | :--- | :---: |
| **Fast Pass** | Routine bug fixes, feel tuning, polish, or short iteration videos (default when no major UI/art/system overhaul is requested) | Step 1 (Audio + targeted frames) → Step 2 (Concise 2-page Design-Only doc) → Step 5 (`INDEX.md` + `/goal` prompt). **Skip** concept art, web searches, and Design Council. | **~2–3 min** |
| **Full Pass** | Major UI/UX redesigns, new core mechanics, art/material overhauls, or when the user asks for full/deep feedback | Everything in Fast Pass **plus** 1–2 targeted concept mockups (only where visuals are ambiguous), web references only for *new* benchmark problems, and Step 3–4 (Single-Round 2-Reviewer Design Council + direct edits). | **~5–8 min** |

## Design-Only Boundary (Hard Rule)

- **Own in `design-doc.md`:** Player-facing intent, root-cause feel/UX diagnosis,
  behavioral invariants, state rules, exact production UI copy, visual/audio
  direction, scope cuts, and normal-speed play acceptance tests.
- **Leave to the implementation agent:** C++ struct layouts, byte-level save
  serialization, `Dt` plumbing, pixel coordinate tables, and internal unit-test
  refactors. (Brief pointers to confirmed bugs like a Z-fighting mesh or an
  inverted formula are fine; multi-page C++ engineering specs are not.)

---

## Output Directory & `.gitignore` Hygiene

All outputs live in the active project root under:

```text
<project-root>/_Knowledge/_ReviewFeedback/<YYYY-MM-DD>_<short-descriptive-slug>/
├── INDEX.md            # Searchable master hub: metadata, summary, callout table, visuals, links
├── transcript.md       # Full timestamped transcript + master FB-XX callout table
├── design-doc.md       # Concise Design-Only AAA specification
├── council-review.md   # Single-round Design Council notes & resolutions (Full Pass only)
├── goal-prompt.md      # Paste-ready /goal prompt generated via goalcreate
├── frames/             # Targeted before-state frames only for visually ambiguous callouts
├── concepts/           # 1–2 targeted concept mockups (Full Pass only, when needed)
└── refs/               # External game/media references (Full Pass only, when new refs needed)
```

Before writing outputs:
1. **Verify `.gitignore`**: If `.git` exists, ensure `_Knowledge/_ReviewFeedback/` is listed in `<project-root>/.gitignore`. Add it if missing.
2. **Name clearly**: `YYYY-MM-DD_<short-kebab-slug>` (append `-2`, `-3` if multiple sessions occur the same day).
3. **Update master log**: Append one row to `<project-root>/_Knowledge/_ReviewFeedback/INDEX.md` (creating it if needed).

---

## Step 1: Video Review & Transcript

1. **Transcribe audio first**: If the video exceeds 100 MB, extract a lightweight mono MP3 via `ffmpeg` (`-vn -ac 1 -ar 16000 -b:a 64k`) to scratch and read the full audio before inspecting any frames.
2. **Inspect ONLY visually ambiguous moments**: Pull targeted stills or short low-size clips *only* where seeing the screen actually changes the diagnosis (e.g., unfair misses, Z-fighting, UI overlap, shader/lighting issues). Skip extracting stills for pure audio comments or praise.
3. **Catalog 100% of callouts**: Write `transcript.md` with video metadata, full timestamped transcript, and the **Master Callout Table** (`FB-01`, `FB-02`, ... with `ID`, `Timestamp`, `Direct Quote / Paraphrase`, `Visual Observation`, `Category`, `Priority`).

---

## Step 2: Concise Design-Only Specification

- Follow the Model Routing rules above (author directly in-context if falling back to the active orchestrator model).
- **Length target:** ~2 pages (Fast Pass) or ~3–5 pages (Full Pass).
- **100% Callout Coverage:** Top-level **Callout Traceability Matrix** (`FB-ID -> Priority -> Section -> Decision -> Acceptance Test`) + dedicated responses with zero silent drops.
- For each callout or cluster:
  - **Root-Cause Diagnosis** (clearly mark unverified hypotheses as hypotheses to instrument/verify).
  - **Design Proposal** (mechanics, feel contracts, timing/responsiveness invariants, visual/audio cues—no C++ plumbing or pixel tables).
  - **Exact Production UI Copy** (final strings for any touched menu, modal, toast, tooltip, or HUD label—no placeholders).
  - **Preserve / Cut** + **Normal-Speed Play Acceptance Test**.
- *(Full Pass only)* Launch 1–2 targeted concept mockups in parallel only where visual direction is genuinely ambiguous, and add `refs/references.md` only for *new* benchmark problems not already established in `_Knowledge/`.

---

## Step 3: Single-Round Design Council *(Full Pass Only — Skip on Fast Pass)*

A lightweight, **design-only** spin-off of the `council` pattern (keep any standalone coding `council` skill untouched).

1. **Dispatch 2 read-only reviewers in parallel** at high reasoning effort:
   - **Reviewer A — Game Director & Feel/UX Lead**: Audits player feel, input ergonomics, visual/audio readability, UI copy clarity, and hidden UX traps.
   - **Reviewer B — Systems & Scope Skeptic**: Audits 100% `FB-XX` coverage, behavioral invariants & economy/synergy edge cases, guardrail adherence, and ruthless scope cuts / playtest gating.
2. **Strict Read Scope (Fast & Cheap):** Instruct both reviewers to read **ONLY** `transcript.md`, `design-doc.md`, and the project's vision/guardrails doc (plus `concepts/` if visual). **Explicitly forbid opening C++ source files** or deducting for omitted code plumbing, byte layouts, pixel tables, or unit-test refactors.
3. **Wait for both reviewers to finish** before editing. Record summaries and informational scores in `council-review.md`.

---

## Step 4: Targeted Direct Edits *(Full Pass Only — Never Run Round 2)*

1. Apply valid design, feel, copy, invariant, or scope fixes directly to `design-doc.md` via `edit_file` (do **not** spawn a full-doc rewrite delegate).
2. Record `Accepted / Adapted / Rejected` resolutions in `council-review.md`.
3. **Stop after 1 round** unless the user explicitly requests another—real verification belongs in the playable build.

---

## Step 5: Assemble Searchable `INDEX.md` & Generate `/goal` Prompt

1. **Write session `INDEX.md`** using [references/session-templates.md](./references/session-templates.md) and append a row to `<project-root>/_Knowledge/_ReviewFeedback/INDEX.md`.
2. **Generate `/goal` prompt via `goalcreate`**: Follow `goalcreate/SKILL.md` strictly, referencing exact absolute paths to `INDEX.md` and `design-doc.md` (plus `concepts/` and `refs/` if present). Save to `goal-prompt.md`.
3. **Final reply to the user**: Provide clickable links to all generated files, note the mode (`Fast Pass` / `Full Pass`) and models used, and end with the paste-ready `/goal` prompt (with Agent Roster header) in a single plain-text code block.
