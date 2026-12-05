import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

export type PushPreference = 'enabled' | 'removing';

interface PushChoice {
  hostId: string;
  deviceId: string;
  preference: PushPreference;
}

export interface PushSettings {
  get(hostId: string, deviceId: string): PushPreference | undefined;
  set(hostId: string, deviceId: string, preference?: PushPreference): Promise<void>;
}

const CHOICES_KEY = 'choices';

export class HarmonyPushSettings implements PushSettings {
  private readonly prefs: preferences.Preferences;
  private choices: PushChoice[];
  private pending: Promise<void> = Promise.resolve();

  private constructor(prefs: preferences.Preferences, choices: PushChoice[]) {
    this.prefs = prefs;
    this.choices = choices;
  }

  static async open(context: common.UIAbilityContext): Promise<HarmonyPushSettings> {
    const prefs = await preferences.getPreferences(context, 'orcanext-harmony-push');
    const value = await prefs.get(CHOICES_KEY, '[]');
    const choices = typeof value === 'string' ? JSON.parse(value) as PushChoice[] : [];
    if (!Array.isArray(choices)) throw new Error('Unable to read Push Kit preferences');
    return new HarmonyPushSettings(prefs, choices);
  }

  get(hostId: string, deviceId: string): PushPreference | undefined {
    const preference = this.choices.find(choice => choice.hostId === hostId && choice.deviceId === deviceId)?.preference;
    return preference === 'enabled' || preference === 'removing' ? preference : undefined;
  }

  set(hostId: string, deviceId: string, preference?: PushPreference): Promise<void> {
    const write = this.pending.then(async () => {
      const previous = this.choices;
      const choices = previous.filter(choice => choice.hostId !== hostId);
      if (preference) choices.push({ hostId, deviceId, preference });
      try {
        await this.prefs.put(CHOICES_KEY, JSON.stringify(choices));
        await this.prefs.flush();
        this.choices = choices;
      } catch (error) {
        await this.prefs.put(CHOICES_KEY, JSON.stringify(previous));
        throw error as Error;
      }
    });
    this.pending = write.catch(() => {});
    return write;
  }
}
