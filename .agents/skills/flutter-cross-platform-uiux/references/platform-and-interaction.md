# Platform and interaction

## 8. Native Window & Platform Experience

### 8.1 General Desktop Rules

For macOS, Windows, and Linux:

- Preserve native window decorations by default.
- Allow normal resize and movement.
- Support maximize and restore according to host-platform behavior.
- Distinguish maximize from fullscreen.
- Respect system focus behavior.
- Avoid duplicating native close/minimize/maximize controls.
- Avoid adding interactive content over native window buttons.
- Support multiple monitors and different display scaling settings.
- Restore window geometry where practical and safe.
- Ensure restored windows remain accessible when display configuration changes.
- Choose minimum window sizes according to content usability.

Do not implement custom window chrome simply to make all platforms look identical.

### 8.2 macOS

Follow macOS conventions:

- Preserve native window controls and their system behavior.
- Use the system application menu bar for appropriate commands.
- Provide Settings in the application menu.
- Support Command+, for Settings.
- Use appropriate Command-based keyboard shortcuts.
- Distinguish closing a window from quitting the application.
- Respect native fullscreen and window management behavior.
- Avoid unnecessary settings buttons in the main window toolbar.
- Respect menu, Dock, and application activation conventions.

Custom titlebar integration must not compromise native controls.

### 8.3 Windows

Follow Windows conventions:

- Preserve native titlebar controls.
- Support minimize, maximize, restore, and close.
- Preserve standard titlebar dragging and double-click behavior.
- Preserve operating-system window snapping where supported.
- Support context menus and keyboard interaction.
- Provide an accessible Settings entry.
- Support conventional Control-based shortcuts where appropriate.
- Respect system scaling, high contrast, and focus behavior.

### 8.4 Linux

Treat Linux as a family of desktop environments, not a single visual system.

Consider:

- GNOME
- KDE Plasma
- X11
- Wayland
- Desktop themes
- Window manager and compositor differences

Use the native embedding/toolkit window mechanism where practical.

Native decorations may be client-side or server-side depending on the environment. Do not assume one universal decoration model.

Avoid hardcoded window-control positions.

Do not assume a particular global menu system or panel layout exists.

Validate behavior on the actual supported desktop environments.

### 8.5 Android & iOS

Mobile platforms use their own system window and application lifecycle conventions.

Do not copy desktop window controls into mobile UI.

Support:

- System navigation and back behavior
- Touch interaction
- Safe areas and system insets
- Software keyboard
- Portrait and landscape layouts where applicable
- Split-screen and resizable-window environments where supported
- Foreground/background lifecycle transitions
- Platform accessibility services
- System appearance and text scaling

Do not assume that mobile apps always occupy the entire physical display.

### 8.6 Platform Capability Abstraction

Expose platform-specific behavior through narrowly scoped capabilities or adapters.

Examples:

- Native menu support
- Application lifecycle
- Window management
- System shortcuts
- File picker
- Notifications
- Secure storage

Do not replicate these capabilities separately in every business screen.

### 8.7 Window Lifecycle

Explicitly distinguish:

- Close Window
- Quit Application
- Minimize / Restore
- Maximize / Unmaximize
- Enter / Exit Fullscreen
- Background / Foreground
- Lock / Unlock when applicable

Define expected outcomes according to the application's product and security requirements.

Do not silently assume that closing a window should terminate the process, minimize to tray, or keep the application running.

For applications handling sensitive information, assess privacy and lock behavior when the application loses focus, becomes backgrounded, or is closed.

---

---

## 9. Interaction Design

### Desktop Interaction

Evaluate:

- Mouse hover
- Right-click context menus
- Keyboard navigation
- Focus visibility
- Keyboard shortcuts
- Multi-selection
- Drag and drop where useful
- Scroll wheels and trackpads
- Tooltip behavior
- Menu keyboard accessibility
- Text selection and editing

### Touch Interaction

Evaluate:

- Touch target sizing
- Tap feedback
- Scrolling and gestures
- Software keyboard avoidance
- Navigation and back behavior
- Long-press actions where appropriate
- Focus and dismissal behavior

### Shared Interaction Rules

- Every action should provide appropriate feedback.
- Destructive operations need appropriate safeguards.
- Error messages must explain the problem and support recovery.
- Loading indicators must represent actual states.
- Empty states should make the next reasonable action clear.
- Keyboard-only operation should remain possible for suitable desktop workflows.
- Interactions should be discoverable without relying exclusively on gestures or hidden menus.

---

---

## 10. Accessibility Requirements

Treat accessibility as a baseline requirement, not an optional enhancement.

Check:

- Semantic labels for interactive controls
- Correct keyboard focus order
- Visible focus indication
- Screen-reader usability
- Adequate text and non-text contrast
- Appropriate touch target sizing
- Text scaling
- High-contrast behavior where supported
- Meaningful loading and error announcements
- Reduced motion preferences where supported

Use WCAG 2.2 AA as a general accessibility reference where applicable, while also respecting platform-specific guidance.

For ordinary text, target at least 4.5:1 contrast; for qualifying large text, at least 3:1, subject to WCAG exceptions.

Use platform-appropriate touch-target standards rather than imposing mobile dimensions on all desktop controls.

Automated accessibility tests do not replace assistive-technology testing.

---
