---
name: goalcreate
description: Turn a rough game idea, playtest feedback or existing design into a concise, paste-ready /goal creative prompt. Use when the user asks for /goalcreate, a game goal prompt or a rewrite for Goal mode. Direct requests to build, debug or run a game belong outside this skill.
---

Write a brief another agent can act on in a fresh thread. Default to drafting only. Leave running sessions, files and goals alone unless separately asked to act.

## Find the heart of this game

Use the conversation and relevant project notes before asking questions. If a named benchmark or creator's technique matters, check original sources before attributing specifics. For ordinary creative requests, invent freely within the brief. If the idea is sparse, choose a strong direction. Ask one short question only if the missing answer would change the game fundamentally and context cannot resolve it.

Decide what the player wants to do twice, what makes the second attempt different, and which moment would make someone call a friend over. For a redesign, keep the strongest part of the previous version, capture the actual complaint and describe how the player would notice the improvement. Carry over real project paths, constraints and scope. Drop rejected solutions and incidental details from earlier experiments.

## Team direction for T3 Code

Read `~/.t3/models.md` (plus `~/.t3/models.local.md` if present) and cross-check live `orchestrator_capabilities` when available. For substantial game builds or redesigns, always print a compact **Agent Roster** right at the top (outside the `/goal` code block) populated from `models.md` so the user can see who owns each role at a glance and swap any rate-limited or disabled provider before pasting. `/goal` alone does not select effort, so include the recommended T3 reasoning picker for the parent thread:

```text
Agent Roster (swap any rate-limited provider before pasting):
- Orchestrator / Parent (T3 picker): <top Implementation/Integration model + effort from models.md> (fallback: <next>)
- Creative Direction (early cuts): <top Creative Direction model from models.md> (if enabled)
- Implementation & Tests: <top Implementation model from models.md> (fallback: parent / available coding model)
- Independent Review: <opposite reviewer from models.md> + <top Video/Motion model for motion/capture review>
```

Keep the creative brief first inside the `/goal` block. Include the following responsibilities compactly inside the generated prompt so they survive a fresh thread. Adapt the roles to explicit requests, solo work and budget. Drafting the prompt never starts a team.

- Explicitly request T3 delegation for this build. Have the parent own integration and the playable result. Follow `~/.t3/models.md` + `orchestrator_capabilities` to assign Creative Direction (early cuts if enabled), Implementation & Tests (one writer per system), and a fresh Independent Reviewer (+ motion/capture reviewer when connected) after the first playable pass. Give reviewers the brief and evidence before any builder assessment. Ask for a reproducible objection, then fix and replay material findings before handoff. No nested delegation.
- Make specialist roles conditional on actual availability. State missing capabilities, honor any mandatory provider choices, and keep authorized local work moving. Never assume credentials, buy access or upload private footage without permission. For a small solo test, use a contrasting replay instead of a team.
- Tailor a comparison to the player fantasy. For example, can a stationary player clear the same encounter as one who deliberately aims, both before and after upgrades? Define the expected difference and what to revisit if it disappears.

## Write the prompt

After the Agent Roster header, return one copyable plain-text code block beginning with `/goal` followed by the task. Use a direct, conversational voice. Aim for roughly 180–400 words for an open-ended prototype, shorter when the idea is simple. Avoid preambles, multiple options, checklists and project management prose.

- Open with the fantasy and put the reader in the first playable scene. Give the player a verb, an object and a reason to act.
- Describe one signature moment in motion. Link the player's input to a visible or audible consequence and a new possibility. For example, a magnet tears the doors off a wreck, then the player swings the hanging steel through the next car. Invent a moment specific to this game.
- Give the game an artistic point of view. Describe framing, atmosphere, material, movement or contrast that would make an unlabeled screenshot recognizable. When using references, say which quality each contributes. Leave room for original work.
- Show how skill, discovery or power changes the experience if appropriate. Protect the scope of a focused experiment. Leave implementation, tuning and feature counts open unless required. Never assume a fresh project, browser, engine, runtime budget, public hosting or commercial release.
- Close with a concrete quality test for the riskiest interaction. Ask the builder to run the actual game, inspect normal-speed play, improve the weakest moment and replay it before delivering a playable result. Choose a revealing situation such as a near miss or a curious detour. Keep standing workflow rules out of the brief.

Read it once as a stranger with only this prompt. Replace interchangeable praise with something the player can see, feel or choose. Preserve explicit requirements. Cut anything that distracts from the experience.
