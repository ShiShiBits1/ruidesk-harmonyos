import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';

export const OPT_APP_THEME = 'desklink-app-theme';
export const OPT_APP_LANGUAGE = 'desklink-app-language';

export function applyTheme(context: common.UIAbilityContext, theme: string): void {
  let mode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
  if (theme === 'light') {
    mode = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  } else if (theme === 'dark') {
    mode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }
  context.getApplicationContext().setColorMode(mode);
}

export function applyLanguage(context: common.UIAbilityContext, language: string): void {
  const locale = language === 'en-US' || language === 'zh-Hans' ? language : i18n.System.getSystemLanguage();
  context.getApplicationContext().setLanguage(locale);
}
