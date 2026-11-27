import { sleep } from 'k6';
import { STATE_ACTIONS } from './actions.ts';
import { HEAVY_GRAPH, NORMAL_GRAPH, nextState } from './Definitions/markov.ts';
import { VuContext } from './Definitions/types.ts';

export { options } from './scenarios.ts';

const USER_COUNT = Number(__ENV.USER_COUNT || 1000);
const randPause = ([min, max]: [number, number]): number => min + Math.random() * (max - min);

function getContext(): VuContext {
  const g = globalThis as unknown as { __vuCtx?: VuContext };
  if (!g.__vuCtx) {
    g.__vuCtx = {
      state: 'FEED',
      userId: String(((__VU - 1) % USER_COUNT) + 1),
      isHeavy: __ENV.VU_TYPE === 'heavy',
      feedItems: [],
      cursor: null,
      currentPostId: null,
      likedPostIds: new Set(),
    };
  }
  return g.__vuCtx;
}

export default function (): void {
  const ctx = getContext();
  const graph = ctx.isHeavy ? HEAVY_GRAPH : NORMAL_GRAPH;
  const node = graph[ctx.state];

  if (node.pauseBefore) sleep(randPause(node.pauseBefore));

  // Execute HTTP call if state is an action node (skipped automatically for BRANCHE)
  STATE_ACTIONS[ctx.state]?.(ctx);

  if (node.pauseAfter) sleep(randPause(node.pauseAfter));

  // Transition to next Markov state
  ctx.state = nextState(graph, ctx);
}