# Workflow and acceptance

For Keelune, apply the [change gates](../../../../.trellis/spec/guides/change-gates.md) within the execution permissions in [AGENTS.md](../../../../AGENTS.md) and the user’s current request. The stages below describe available methods; they do not independently authorize tests, builds, application launches, or full acceptance campaigns.

## 11. UI Design & Implementation Workflow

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

Capture screenshots from a running application when supported by the environment.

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

---

## 12. UI/UX Acceptance Criteria

### 12.1 Visual Quality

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

### 12.2 Responsive Quality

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

### 12.3 Native Experience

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

### 12.4 Interaction Quality

Verify:

- Primary tasks can be completed
- Navigation works consistently
- Focus is not unexpectedly lost
- Commands have correct enabled/disabled states
- Keyboard shortcuts do not conflict
- Destructive operations are adequately protected
- Loading and failure states are handled
- User input is not unintentionally lost

### 12.5 Accessibility

Verify applicable accessibility criteria with automated tests and manual review.

Critical keyboard, reading, contrast, or interaction barriers must be treated as release-blocking defects where they prevent essential use.

### 12.6 Performance

When relevant:

- Profile important animations and scrolling
- Avoid unnecessary rebuilds
- Avoid blocking UI interactions
- Examine large lists and complex content
- Check window resizing for rendering instability

Use project-defined performance budgets where available.

Do not declare performance acceptable solely because the application compiles.

---

---

## 13. Testing & Evidence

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

---

## 14. Quality Gates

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

---

## 15. Output Format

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
