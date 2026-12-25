# Video Feedback Session Templates

Use these clean, searchable Markdown templates when creating files in
`<project-root>/_Knowledge/_ReviewFeedback/<YYYY-MM-DD>_<slug>/`.

## 1. Session `INDEX.md`

```markdown
# Video Feedback Review: <Session Title>

- **Date:** YYYY-MM-DD
- **Mode:** Fast Pass | Full Pass
- **Project:** <Project Name>
- **Source Video:** `<absolute/path/to/video.mp4>`
- **Video Review & Transcript:** <Model>
- **Documentation Author:** <Model> *(note fallback reason if applicable)*
- **Design Council:** <Reviewer A> (<X/10>), <Reviewer B> (<X/10>) *(Full Pass only)*

## Quick Navigation

- [Transcript & Callout Log](./transcript.md)
- [Design & UI Specification](./design-doc.md)
- [Design Council & Resolution Log](./council-review.md) *(Full Pass only)*
- [External Game & Media References](./refs/references.md) *(if created)*
- [Copy-Paste `/goal` Prompt](./goal-prompt.md)

## Executive Summary

<3-5 sentences capturing the core player-feel diagnosis, biggest upgrades, and what is being preserved.>

## Callout Traceability Matrix

| ID | Timestamp | Callout | Category | Priority | Design Section | Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| FB-01 | 00:18 | <short summary> | Feel/Controls | P1 | [Section](./design-doc.md#fb-01) | Addressed |

## Visual Gallery (Before Frames & Concepts)

| Before (Video Frame) | Target Concept |
| :--- | :--- |
| ![FB-01 Before](./frames/FB-01_00m18s.png) | ![Concept 01](./concepts/concept-01.png) |

## Ready-to-Paste `/goal` Prompt

See [goal-prompt.md](./goal-prompt.md).
```

## 2. Top-Level `_Knowledge/_ReviewFeedback/INDEX.md`

```markdown
# Review Feedback Sessions

| Date | Session | Mode | Callouts | Doc Model | Summary |
| :--- | :--- | :--- | :---: | :--- | :--- |
| YYYY-MM-DD | [<slug>](./<YYYY-MM-DD>_<slug>/INDEX.md) | Full Pass | 12 | Opus 5.6 | <one-line summary> |
```

## 3. `refs/references.md`

```markdown
# External Game & Media References

## REF-01: <Game / Media Title> — <Specific Mechanic, UI, or Visual Element>

- **Applies To:** `FB-01`, `FB-04`
- **Source:** [<Title>](https://...) *(timestamp if video: MM:SS)*
- **What It Solves:** <Concrete explanation of why this works for the player>
- **Exact Quality to Borrow:** <Specific timing, framing, color contrast, audio cue, or interaction rule>
- **Adaptation for This Game:** <How to make it native to our art/mechanics instead of a generic copy>
```
