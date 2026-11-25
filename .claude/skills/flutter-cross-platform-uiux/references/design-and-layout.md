# Design and layout

## 3. Design Authority & References

Use official design systems as references, not as mandatory component libraries.

### Official references

**Apple Human Interface Guidelines**

https://developer.apple.com/design/human-interface-guidelines/

Use for macOS and iOS navigation, menus, window behavior, keyboard interaction, touch interaction, accessibility, and platform conventions.

**Material Design 3**

https://m3.material.io/

Use for Android interaction conventions, mobile navigation, components, typography, color systems, and accessibility.

**Microsoft Windows Design / Fluent**

https://learn.microsoft.com/windows/apps/design/

https://fluent2.microsoft.design/

Use for Windows window behavior, desktop interactions, navigation, command surfaces, and visual patterns.

**GNOME Human Interface Guidelines**

https://developer.gnome.org/hig/

Use as a Linux desktop design reference, particularly for navigation, window patterns, and desktop interaction.

GNOME is not synonymous with Linux. Also consider KDE Plasma and the behavior of the actual desktop environment.

**Flutter Adaptive Design**

https://docs.flutter.dev/ui/adaptive-responsive

**Flutter Accessibility**

https://docs.flutter.dev/ui/accessibility

### Reference usage rules

1. Prefer current official documentation.
2. Read the relevant design sections for the current task; do not blindly import entire design manuals.
3. Distinguish official requirements from design recommendations.
4. Do not invent design specifications and attribute them to official sources.
5. Do not copy another application's visual identity without justification.
6. When official guidelines conflict, prioritize functionality, usability, product consistency, and important host-platform conventions.
7. Do not assume that SwiftUI, WinUI, GTK, or native Material components are directly available in Flutter.
8. Translate applicable design principles into maintainable Flutter implementations.

---

---

## 4. Design Philosophy

### 4.1 Unified Product Identity

All platforms share:

- Product information architecture
- Feature definitions and business behavior
- Semantic Design Tokens
- Component design language
- Typography hierarchy
- Color semantics
- Iconography
- Interaction feedback principles
- Accessibility expectations

Platform-specific differences belong in capability adapters, layout strategies, or interaction policies.

Do not create separate business feature definitions for different operating systems.

### 4.2 Responsive vs Adaptive

**Responsive Design** determines how content fits the available space.

**Adaptive Design** determines how users interact effectively within that space.

Examples:

- A compact window may require single-column navigation.
- A wide window may support a persistent sidebar and detail pane.
- A desktop layout may offer hover states, context menus, and keyboard shortcuts.
- A touch-oriented layout may use larger interactive targets and different navigation affordances.

Do not assume:

- Desktop always means a wide window.
- Mobile always means a narrow window.
- Landscape always means a wide usable area.
- Linux always uses the same window decorations.
- A touchscreen is unavailable on desktop.

### 4.3 Native Window First

Prefer host-platform window behavior over Flutter-drawn window controls.

Do not implement frameless windows or custom close, minimize, and maximize buttons by default.

Preserve native drag, resize, maximize, restore, fullscreen, close, focus, and window management behavior wherever supported.

Custom titlebar integration requires a documented product need, compatibility review, and explicit design approval.

### 4.4 Progressive Disclosure

Show the most important information and actions first.

Avoid presenting every available command simultaneously.

Use contextual actions, overflow menus, tooltips, and detail views where appropriate.

Prioritize clarity over decorative complexity.

### 4.5 Avoid Unnecessary Redesign

Inspect existing components and design conventions before introducing new patterns.

Prefer extending an established Design System over adding another component library or visual language.

---

---

## 5. UI Architecture

Separate the interface into three conceptual layers.

### Layer A: Native Platform Window

Responsibilities:

- Native window decorations
- Window controls
- Dragging and resizing
- Minimize, maximize, restore, and fullscreen
- Native application menus where appropriate
- Window lifecycle
- Window positioning and restoration
- OS-level integrations

The host operating system or native platform embedding should own these behaviors wherever practical.

### Layer B: Adaptive Application Shell

Responsibilities:

- Primary and secondary navigation
- Sidebar
- Application toolbar
- Search entry
- Breadcrumbs
- Settings entry
- Contextual actions
- Responsive layout
- Navigation history and focus coordination

This layer uses the unified Design System while adapting to available space and platform interaction expectations.

### Layer C: Shared Business UI

Responsibilities:

- Business screens
- Content lists and detail views
- Forms and editors
- Dialog content
- Search results
- Empty, loading, and error states

Business functionality should remain independent from platform-specific window control logic.

### Architecture constraints

- Keep domain logic separate from presentation.
- Centralize platform capability detection.
- Avoid scattering operating-system checks throughout business Widgets.
- Avoid scattering hardcoded dimensions across screens.
- Reuse components rather than duplicating them for every platform.
- Preserve feature state when switching between responsive layouts.
- Use platform-specific code only when actual capabilities or interaction conventions require it.

---

---

## 6. Design System Requirements

Before implementing substantial UI work, inspect or establish a project-level Design System.

### 6.1 Semantic Tokens

Provide reusable tokens for:

- Colors: background, surface, text, border, accent, success, warning, error
- Typography: font family, sizes, weights, line heights
- Spacing: consistent spacing scale
- Radius: corners for different component types
- Elevation: shadows and surface hierarchy
- Motion: animation duration and curves
- Density: layout and control density
- Icon sizes
- Component dimensions

Use semantic names rather than visual descriptions.

For example, prefer `colorScheme.surface` or a project semantic token instead of embedding literal hex colors in screens.

### 6.2 Themes

Support:

- Light theme
- Dark theme
- System theme following
- Appropriate contrast and readability
- Consistent status colors
- Theme changes without broken or stale UI

Respect high-contrast and accessibility settings where supported.

### 6.3 Component States

Interactive components must consider:

- Default
- Hover
- Focus
- Pressed
- Selected
- Disabled
- Loading
- Error
- Success, when applicable

Do not design only the default state.

### 6.4 Shared Component Library

Use shared components for recurring patterns such as:

- Buttons and icon buttons
- Text fields and search fields
- Lists and list items
- Navigation
- Sidebars and tree views
- Dialogs and popovers
- Context menus
- Tooltips
- Empty states
- Loading and error feedback
- Forms and validation
- Notifications and progress indicators

Do not introduce a new custom component if an existing component already satisfies the requirements.

### 6.5 Flutter Implementation

Prefer Flutter's established layout, theming, semantics, and interaction APIs.

Reuse the project's existing state-management solution.

Do not introduce a new state-management framework solely for a UI task.

Keep layout, theme, platform capabilities, and business state appropriately separated.

---

---

## 7. Responsive Layout Specification

### 7.1 Layout Strategy

Base layout decisions on available constraints, not operating-system identity.

Prefer `LayoutBuilder` when adapting a component to its parent constraints.

Use `MediaQuery.sizeOf` and relevant media information when window-level dimensions are required.

Use flexible constraints instead of fixed dimensions wherever practical.

### 7.2 Layout Classes

Use these as initial design categories, not universal fixed breakpoints:

| Class | Typical behavior |
|---|---|
| Compact | Single-column layouts and progressive navigation |
| Medium | Navigation rail or limited multi-pane layout |
| Expanded | Persistent navigation and multi-pane layouts |
| Large Expanded | Constrained content width, richer workspaces, optional additional detail panes |

Choose actual breakpoints according to content requirements.

Breakpoints must be centralized and documented.

Do not use arbitrary breakpoints throughout individual screens.

### 7.3 Layout Rules

1. Preserve access to core functionality at all supported sizes.
2. Avoid unnecessary horizontal scrolling.
3. Constrain reading widths and oversized forms on large displays.
4. Allow content areas to flex and scroll naturally.
5. Avoid overflowing dialogs or popovers.
6. Account for long text, localization, and increased text scaling.
7. Maintain selection, input, and navigation state when layouts change.
8. Do not make important functionality available only through hover.
9. Avoid unnecessary information duplication across panes.
10. Consider window resize transitions, not just static screen sizes.

### 7.4 Adaptive Navigation

Choose navigation based on information architecture and available width.

Examples:

- Compact: navigation between focused screens
- Medium: navigation rail with a primary content region
- Expanded: persistent sidebar, list, and detail view where appropriate

Do not force multi-pane desktop navigation onto a narrow mobile screen.

Do not force a mobile bottom navigation pattern onto every desktop layout.

Use shared navigation destinations and state even when presentation differs.

---
