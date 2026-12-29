import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { getNode, hvigor } from '@ohos/hvigor';
import { hapTasks, OhosHapContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';

// DevEco 26.0.1 downsamples the launcher layers to 512 px and turns the opaque
// background into alpha 254. Keep restool's checks, resource IDs and layer JSON,
// but package the original PNGs before the normal HAP packing and signing steps.
hvigor.nodesEvaluated(() => {
  const node = getNode(__filename);
  const context = node.getContext(OhosPluginId.OHOS_HAP_PLUGIN) as OhosHapContext;
  const source = join(hvigor.getRootNode().getNodePath(), 'AppScope/resources/base/media');
  context.targets(target => {
    if (target.getTargetName() !== 'default') return;
    node.getTaskByName('default@CompileResource')?.afterRun(() => {
      const media = join(target.getModulePathDetails().getIntermediatesRes(), 'resources/base/media');
      for (const name of ['background_1024.png', 'foreground_1024.png']) {
        const original = readFileSync(join(source, name));
        const output = join(media, name);
        if (!original.equals(readFileSync(output))) {
          writeFileSync(output, original);
        }
      }
    });
  });
});

export default {
  system: hapTasks,
  plugins: []
};
