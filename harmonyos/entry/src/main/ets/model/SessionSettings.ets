import { ffiGetOption } from '../ohos_ffi';

export const OPT_KEEP_SCREEN_ON = 'desklink-keep-screen-on';
export const OPT_CLIPBOARD_SYNC = 'desklink-clipboard-sync';
export const OPT_DEFAULT_VIEW_SCALE = 'desklink-default-view-scale';
export const OPT_DEFAULT_QUALITY = 'desklink-default-quality';
export const OPT_DEFAULT_CODEC = 'desklink-default-codec';
export const OPT_DEFAULT_VIEW_ONLY = 'desklink-default-view-only';
export const OPT_SHOW_REMOTE_CURSOR = 'desklink-show-remote-cursor';

export function sessionPreferenceEnabled(key: string): boolean {
  return ffiGetOption(key) !== 'N';
}
