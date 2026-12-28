import { ColorMetrics } from '@kit.ArkUI'

/** Shared visual tokens. User-selected chat backgrounds and agent colors stay independent. */
export class AppTheme {
  static readonly paper: Resource = $r('app.color.theme_paper')
  static readonly surface: Resource = $r('app.color.theme_surface')
  static readonly surfaceMuted: Resource = $r('app.color.theme_surface_muted')
  static readonly ink: Resource = $r('app.color.theme_ink')
  static readonly muted: Resource = $r('app.color.theme_muted')
  static readonly accent: Resource = $r('app.color.theme_accent')
  static readonly accentFill: Resource = $r('app.color.theme_accent_fill')
  static readonly accentSoft: Resource = $r('app.color.theme_accent_soft')
  static readonly line: Resource = $r('app.color.theme_line')
  static readonly inputLine: Resource = $r('app.color.theme_input_line')
  static readonly danger: Resource = $r('app.color.theme_danger')
  static readonly userBubble: Resource = $r('app.color.theme_user_bubble')
  static readonly assistantBubble: Resource = $r('app.color.theme_assistant_bubble')
  static readonly errorBubble: Resource = $r('app.color.theme_error_bubble')
  static readonly chatBackground: Resource = $r('app.color.theme_chat_background')

  static transparentColor(color: ResourceColor, transparency: number): string {
    const resolved = ColorMetrics.resourceColor(color)
    const alpha = 1 - Math.max(0, Math.min(100, Number.isFinite(transparency) ? transparency : 0)) / 100
    return ColorMetrics.rgba(resolved.red, resolved.green, resolved.blue, alpha).color
  }
}
