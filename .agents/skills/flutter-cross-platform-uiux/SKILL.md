---
name: flutter-cross-platform-uiux
description: Design, implement, or review Flutter application UI across macOS, Windows, Linux, Android, and iOS, including adaptive layout, navigation, native window behavior, accessibility, and visual acceptance. Use for UI tasks; skip unrelated Core, storage, or business logic work.
---

# Flutter cross-platform UI/UX

Design one coherent product with layouts and interactions adapted to available space, input, and host-platform conventions. Apply only the parts relevant to the requested UI task; an isolated bug does not call for an application redesign.

Before editing, inspect this repository's `AGENTS.md`, current plan/progress and relevant ADRs when available, plus existing Flutter theme, widgets, navigation, and platform adapters. Existing project decisions and the user's request take precedence over generic guidance here. In Keeplune, Rust owns business state; keep domain logic out of widgets. Use the pinned Flutter toolchain with `fvm flutter`. Never expose synthetic vaults, credentials, diagnostics, or engineering acceptance information in the product UI.

For substantial work, define the user task, layout behavior, interaction states, accessibility needs, and applicable verification before implementation. Reuse established components and theme tokens. Prefer constraint-based layout, native window controls, and narrow platform capability adapters. Preserve selection, edits, and focus through resize and lifecycle changes. Check sensitive content and lock behavior when platform events affect a window.

For Keeplune visual and interaction decisions, read `docs/design/KEEPLUNE_UI_GUIDE.md` from the repository root. It is the single project UI guide; references below are generic workflow guidance, not competing product specifications.

Read only the relevant reference:

- [Design and layout](references/design-and-layout.md): design guidance, UI architecture, tokens, themes, responsive layout, navigation.
- [Platform and interaction](references/platform-and-interaction.md): desktop/mobile conventions, window lifecycle, input, accessibility.
- [Workflow and acceptance](references/workflow-and-acceptance.md): implementation process, visual/responsive/native checks, testing evidence, reporting.
- [Documentation and decisions](references/documentation-and-decisions.md): project UI documentation, anti-patterns, tradeoff priorities.

Use current official platform/Flutter guidance for the actual target when platform details matter. Verify with applicable tests and running UI; a build or widget test does not prove native behavior, visual quality, or assistive-technology use. Report what was tested and what remains unverified without implying unsupported platforms are accepted.
