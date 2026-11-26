# Workflow and acceptance

For Keelune, apply the [spec index](../../../../docs/dev/index.md) within the execution permissions in [AGENTS.md](../../../../AGENTS.md) and the user’s current request. The stages below describe available methods; they do not independently authorize tests, builds, application launches, or full acceptance campaigns.

## Keelune UI checklist

Choose states by the scope of the change. At minimum, check the state that triggered the issue and its neighboring states. A full product re-verification is not required each time.

| Dimension | What to compare |
| --- | --- |
| Static structure | Information order, reading axis, alignment, type size, density, color roles, icon outline and visual center; the shared position when switching between reading and editing. |
| Action feedback | Default, hover, pressed, pointer leave, keyboard focus, selected, disabled, busy. Pointer clicks leave no keyboard focus decoration; Tab focus stays clear. |
| State changes | Empty, long content, error, read-only, cancel, unmodified/modified. Candidate text, button labels and expanding options do not cause unintended panel jumps. |
| Space constraints | Affected wide, narrow and short windows, text scaling and scrolling. Popovers stay attached to their triggers, required actions stay reachable, and fixed bottom bars do not overlap content. |
| Real wiring | The page is reachable from its production entry and uses shared components, real data projections and commands. HTML demo behavior does not become business rules in Flutter. |

When the user asks for run verification, launch this round's actual build, reproduce the relevant states with synthetic data, compare screenshots with the HTML under the same conditions, fix differences and recheck. Record the app path, source revision, window size, actions and evidence location. A screenshot proves only the observed state; record automated tests, builds, actual runs and user acceptance separately. A successful build alone does not establish visual alignment.

When the user will verify personally, complete the source-to-design comparison, deliver the local Release as requested, and record the run status as "not run, pending user verification". Complete necessary verification within existing authorization; leave parts without evidence open and do not infer a pass.

## UI Design & Implementation Workflow

Always follow the stages relevant to the task.

### Stage 1: Inspect

Before changing code:

1. Understand the requested user experience.
2. Inspect the existing application architecture.
3. Identify current themes and shared components.
4. Inspect navigation and application shell conventions.
5. Identify existing responsive patterns.
6. Identify platform-specific capabilities.
7. Review the relevant official design guidance.
8. Check for existing tests and UI snapshots.

Do not redesign working features without a justified reason.

### Stage 2: Design

Define:

- User goal and primary task
- Information architecture
- Navigation behavior
- Visual hierarchy
- Component composition
- Responsive behavior
- Platform interactions
- Empty/loading/error states
- Accessibility considerations
- Acceptance criteria

For significant UI changes, present a concise design proposal before implementation if the user has requested a design approval stage.

Otherwise, proceed using established project conventions and document important decisions.

### Stage 3: Implement

1. Reuse Design Tokens.
2. Reuse shared components.
3. Keep domain behavior unchanged unless required.
4. Use constraint-based layout.
5. Implement interaction states.
6. Preserve native window behavior.
7. Implement keyboard, mouse, and touch handling where relevant.
8. Add tests where they verify meaningful behavior and are appropriate to the change.
9. Avoid unnecessary dependencies.
10. Keep code readable and maintainable.

Do not optimize only for a single screenshot size.

### Stage 4: Verify

Verify functionality, visual appearance, and platform behavior.

When authorized, select the checks that establish the affected behavior. Static checks, widget tests, integration tests, Golden tests, and live UI validation provide different evidence; an isolated fix does not require all of them.

Capture screenshots from a running application only after the user authorizes running it, as required by AGENTS.md.

Do not claim real-device validation if only Widget Tests have run.

### Stage 5: Refine

Compare the implemented result against:

- The requested experience
- Existing product design conventions
- Relevant official design guidelines
- Defined acceptance criteria

Fix deviations and rerun affected checks.

### Stage 6: Report

Provide a concise implementation and acceptance report with evidence.

---

## UI/UX Acceptance Criteria

### Visual Quality

Verify:

- Consistent spacing and alignment
- Correct typography hierarchy
- Consistent component styling
- Consistent iconography
- Appropriate information density
- Clear primary and secondary actions
- No unintended clipping or overlap
- No unintended overflow
- Correct light/dark appearance
- Correct hover, focus, selected, and disabled states
- No avoidable layout shift

### Responsive Quality

Test at representative logical viewport sizes, including:

- Compact: 360 × 800
- Compact large: 430 × 932
- Medium: 768 × 1024
- Small desktop: 800 × 600
- Desktop: 1280 × 800
- Large desktop: 1920 × 1080

These are testing samples, not mandatory layout breakpoints.

Also test the application's documented minimum window size and actual layout breakpoints.

Verify:

- Continuous resizing
- Pane transitions
- Navigation state preservation
- Dialog and menu positioning
- Long content
- Empty content
- Large text
- Soft keyboard interaction
- System display scaling

### Native Experience

When relevant, verify:

- Close
- Minimize
- Maximize
- Restore
- Fullscreen
- Window drag
- Window resize
- Platform menus
- Settings access
- Keyboard shortcuts
- Focus recovery
- Multi-monitor behavior
- Display scaling changes
- Application lifecycle transitions

A successful Flutter build is not evidence that native window behavior is correct.

### Interaction Quality

Verify:

- Primary tasks can be completed
- Navigation works consistently
- Focus is not unexpectedly lost
- Commands have correct enabled/disabled states
- Keyboard shortcuts do not conflict
- Destructive operations are adequately protected
- Loading and failure states are handled
- User input is not unintentionally lost

### Accessibility

Verify applicable accessibility criteria with automated tests and manual review.

Critical keyboard, reading, contrast, or interaction barriers must be treated as release-blocking defects where they prevent essential use.

### Performance

When relevant:

- Profile important animations and scrolling
- Avoid unnecessary rebuilds
- Avoid blocking UI interactions
- Examine large lists and complex content
- Check window resizing for rendering instability

Use project-defined performance budgets where available.

Do not declare performance acceptable solely because the application compiles.

---

## Testing & Evidence

Use the project's established Flutter tooling.

Recommended validation includes:

- `flutter analyze`
- `flutter test`
- Relevant Widget Tests
- Golden Tests
- Integration Tests
- Flutter accessibility guideline tests
- Profile-mode performance analysis
- Native application interaction testing
- Screenshot-based visual review

Run only commands supported by the actual environment and project setup.

### Golden Test Rules

- Maintain deterministic test conditions.
- Stabilize fonts, viewport size, theme, and rendering environment.
- Keep separate baselines when platform rendering differences require them.
- Never silently regenerate baselines to make failing tests pass.
- Review and explain intentional visual changes.
- Do not treat Golden Tests as a replacement for native window screenshots or interaction tests.

### Actual UI Verification

For visual changes, attempt to:

1. Start the application.
2. Navigate to the relevant screen.
3. Capture the actual interface.
4. Compare it against the approved design and acceptance criteria.
5. Test important sizes and states.
6. Correct visually detectable issues.
7. Capture updated evidence.

When screenshots or UI automation tools are unavailable, state the limitation.

Never claim visual acceptance solely from source-code inspection.

### Validation Status

Every verification item must use one of these states:

- PASS: Tested and passed, with evidence.
- FAIL: Tested and failed.
- BLOCKED: Cannot test because of a known blocker.
- NOT TESTED: Not attempted.
- NOT APPLICABLE: Not relevant to the change.

Do not convert BLOCKED or NOT TESTED into PASS.

---

## Quality Gates

A UI task is complete only when:

1. The requested interaction or layout works.
2. Existing product conventions are preserved or intentionally updated.
3. Relevant responsiveness checks pass.
4. Applicable interaction states are covered.
5. No known critical visual or functional regressions remain.
6. Native window behavior is preserved when affected.
7. Applicable automated checks pass.
8. The acceptance report identifies remaining unverified areas.

Aesthetic approval and release approval are separate from automated test success.

For meaningful visual redesigns, provide evidence for human review rather than automatically claiming subjective design approval.

---

## Output Format

After a substantial UI implementation or review, report:

### Design Summary
- User experience goal
- Design approach
- Official guidelines consulted
- Components reused or introduced

### Implementation Summary
- Major files or components changed
- Responsive behavior
- Platform-specific decisions
- Native window impact

### Validation Matrix

| Area | Status | Evidence |
|---|---|---|
| Visual appearance | PASS / FAIL / NOT TESTED | Screenshot or review |
| Responsive layout | PASS / FAIL / NOT TESTED | Tested sizes |
| Theme behavior | PASS / FAIL / NOT TESTED | Light/dark results |
| Keyboard/mouse/touch | PASS / FAIL / NOT TESTED | Interaction checks |
| Native window behavior | PASS / FAIL / NOT TESTED | Platform test |
| Accessibility | PASS / FAIL / NOT TESTED | Test results |
| Automated tests | PASS / FAIL / NOT TESTED | Commands/results |

### Remaining Issues
- Known defects
- Platform limitations
- Missing evidence
- Follow-up actions

### Final Assessment

Clearly distinguish:

- Implementation complete
- Automated verification complete
- Visual review complete
- Platform acceptance complete
- Ready for release

Do not treat these as interchangeable.

---
