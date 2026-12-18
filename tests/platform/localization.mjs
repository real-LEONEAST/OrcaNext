export const i18nCalls = [];

export function resetLocalization() {
  i18nCalls.length = 0;
}

export const i18n = {
  System: {
    setAppPreferredLanguage(language) {
      i18nCalls.push(language);
    }
  },
  getTimeZone() {
    return { getID: () => 'UTC' };
  }
};

export const resourceManager = {};
