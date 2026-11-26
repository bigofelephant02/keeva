---
name: flutter-cross-platform-uiux
description: Design, implement, or review Flutter application UI across macOS, Windows, Linux, Android, and iOS, including adaptive layout, navigation, native window behavior, accessibility, and visual acceptance. Use for UI tasks; skip unrelated Core, storage, or business logic work.
---

# Keelune Flutter UI workflow

Use this skill for the requested UI change. Keep the scope tied to the user task.

Keelune currently ships only the macOS host. Guidance for Windows, Linux, Android, and iOS applies only when those hosts are added.

## Repository sources

Read [AGENTS.md](../../../AGENTS.md) for execution permissions. Establish the current user request and relevant Git changes, then use:

- [Architecture](../../../docs/dev/architecture.md) for Flutter UI, Rust business state, and platform capabilities.
- [UI standard](../../../docs/dev/ui.md) for product design decisions and shared components.
- [Spec index](../../../docs/dev/index.md) for implementation, review, and evidence requirements.
- [Unified HTML](../../../docs/design/reference/keelune-review.html) for the approved affected page and states. Continue page and component reviews in this file. The standalone Flutter design gallery was retired by the user on 2026-11-14; do not build or extend it as a design source.

The user's current instructions take precedence. Historical Dashboard HTML, screenshots, and ADRs explain earlier decisions; they do not override the current standard. If guidance conflicts with an explicit user decision, update the affected current rule and record the change. Task/progress documents have been removed at the user’s request. Do not recreate them; report implementation and verification in commit and delivery notes.

## Apply the design

Identify the user task, affected states, approved reference, existing semantic components, and data/command source. Reuse `packages/keeplune_ui`; fix shared styling and feedback at the component level. Keep selection, focus, and unsubmitted form input in Flutter; business validation, persisted state, and policies belong in Rust. Platform differences enter through capability injection.

When design changes need review, update the unified HTML first. Once approved, align Flutter with it. An already approved design or an explicitly authorized repair does not require asking for approval again. Preview fixtures and demo controls stay outside the product.

Use `fenv exec flutter`. Compare the implemented page and states with the approved reference, including long content, constrained windows, focus, and stable layout. Follow the spec index (`docs/dev/index.md`) for evidence and the user's authorization for tests, builds, screenshots, and launching. A build proves compilation only. When runtime verification is deferred, record that limitation and keep visual acceptance open.

## Read references only as needed

The following are implementation methods; repository decisions and execution permissions govern their use.

- [Design and layout](references/design-and-layout.md): tokens, themes, constraints, navigation.
- [Platform and interaction](references/platform-and-interaction.md): window lifecycle, input, native behavior.
- [Workflow and acceptance](references/workflow-and-acceptance.md): applicable verification methods and evidence.
- [Documentation and decisions](references/documentation-and-decisions.md): decision recording and anti-patterns.
