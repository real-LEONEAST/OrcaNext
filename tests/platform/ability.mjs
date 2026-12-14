export const common = {};

export const wantAgent = {
  OperationType: { START_ABILITY: 1 },
  WantAgentFlags: { UPDATE_PRESENT_FLAG: 2 },
  calls: [],
  async getWantAgent(info) {
    wantAgent.calls.push(info);
    return {};
  }
};
