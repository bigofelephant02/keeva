# Documentation and decisions

Keelune already maintains [architecture principles](../../../../.trellis/spec/guides/architecture-boundaries.md), [UI standards](../../../../.trellis/spec/keeplune_ui/frontend/ui-standard.md), and [change gates](../../../../.trellis/spec/guides/change-gates.md). Update those sources rather than creating parallel rulebooks.

## 16. Project Documentation

For projects that do not already have equivalent documentation, recommend maintaining:

- `docs/design/DESIGN_SYSTEM.md`
- `docs/design/ADAPTIVE_UI.md`
- `docs/design/WINDOWING.md`
- `docs/design/UI_ACCEPTANCE.md`

Do not automatically generate large documentation sets for trivial UI changes.

Documentation should describe actual project decisions, not merely repeat generic design principles.

The Skill provides the process. Project documents provide the product-specific decisions.

When approved design decisions change, update the relevant documentation and affected tests.

---

---

## 17. Anti-Patterns

Never:

- Build all platforms as identical fixed-size layouts.
- Use operating-system checks as the primary responsive strategy.
- Default to custom frameless desktop windows.
- Draw fake native window controls without justification.
- Assume Linux has one universal desktop UI.
- Mix unrelated design systems without a cohesive strategy.
- Hardcode colors, spacing, and radius throughout business screens.
- Ignore keyboard interaction on desktop.
- Rely entirely on hover for essential functionality.
- Ignore system text scaling.
- Mark an untested platform as supported based on compilation alone.
- Update Golden baselines to hide regressions.
- Treat AI-generated screenshots as evidence of a running application.
- Declare UI complete based only on successful compilation.
- Replace the existing component architecture without considering maintenance costs.

---

---

## 18. Decision Priorities

When making UI/UX decisions, use the following priority order:

1. Functional correctness and protection of user data
2. Accessibility and usability
3. Native operating-system behaviors
4. Consistent product identity
5. Responsive layout quality
6. Visual refinement
7. Performance and maintainability

Performance, maintainability, and accessibility remain mandatory acceptance requirements. This ordering only resolves competing design choices; it does not permit ignoring lower-priority requirements.

When a design cannot satisfy all requirements, explain the tradeoff and choose the least harmful solution.

## Final Principle

**Do not merely make Flutter UI render across platforms. Design an application that behaves naturally, remains visually coherent, adapts to its environment, and can be objectively verified.**
