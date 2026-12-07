import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { AccountIdentity } from './AccountApi';

const encoder = new util.TextEncoder();
const sessionAlias = encoder.encodeInto('desklink-account-session');

export class AccountSession {
  server: string = '';
  id: string = '';
  uuid: string = '';
  token: string = '';
}

let activeSession: AccountSession | undefined = undefined;

function removeSavedSession(): void {
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, sessionAlias);
  try {
    asset.removeSync(query);
  } catch (error) {
    if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) {
      throw new Error('Could not remove saved account session');
    }
  }
}

export function getAccountSession(server: string, identity: AccountIdentity): AccountSession | undefined {
  if (!activeSession) {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, sessionAlias);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const bytes = asset.querySync(query)[0]?.get(asset.Tag.SECRET);
      if (bytes instanceof Uint8Array) {
        activeSession = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(bytes)) as AccountSession;
      }
    } catch (error) {
      if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) {
        throw new Error('Could not read saved account session');
      }
    }
  }
  if (activeSession?.server === server && activeSession.id === identity.id && activeSession.uuid === identity.uuid &&
    typeof activeSession.token === 'string' && activeSession.token.length > 0) {
    return activeSession;
  }
  return undefined;
}

export function saveAccountSession(session: AccountSession, remember: boolean): void {
  activeSession = session;
  if (!remember) {
    removeSavedSession();
    return;
  }
  const attributes: asset.AssetMap = new Map();
  attributes.set(asset.Tag.ALIAS, sessionAlias);
  attributes.set(asset.Tag.SECRET, encoder.encodeInto(JSON.stringify(session)));
  attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
  attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  asset.addSync(attributes);
}

export function clearAccountSession(): void {
  removeSavedSession();
  activeSession = undefined;
}
