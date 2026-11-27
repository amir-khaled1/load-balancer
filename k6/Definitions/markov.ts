import { MarkovGraph, StateName, VuContext } from './types';

export const NORMAL_GRAPH: MarkovGraph = {
  FEED: {
    pauseAfter: [2, 6],
    edges: [
      { to: 'VIEW', weight: 0.45, guard: (ctx) => ctx.feedItems.length > 0 },
      { to: 'FEED', weight: 0.55 },
    ],
  },
  VIEW: {
    pauseAfter: [1, 3],
    edges: [
      { to: 'REACT', weight: 0.60 },
      { to: 'BRANCHE', weight: 0.40 },
    ],
  },
  REACT: {
    // 0s pause
    edges: [{ to: 'BRANCHE', weight: 1.0 }],
  },
  BRANCHE: {
    // Instant routing junction
    edges: [
      {
        to: 'FEED',
        weight: 0.80,
        onTransition: (ctx) => {
          ctx.cursor = null; // Return to top of feed
        },
      },
      { to: 'CREATE', weight: 0.20 },
    ],
  },
  CREATE: {
    pauseBefore: [3, 7], // Typing delay before POST /posts
    edges: [
      {
        to: 'FEED',
        weight: 1.0,
        onTransition: (ctx) => {
          ctx.cursor = null;
        },
      },
    ],
  },
};

// S5 Heavy Profile: fast pauses (0.2–1s), deep feed pagination
export const HEAVY_GRAPH: MarkovGraph = {
  ...NORMAL_GRAPH,
  FEED: {
    pauseAfter: [0.2, 1.0],
    edges: [
      { to: 'VIEW', weight: 0.20, guard: (ctx) => ctx.feedItems.length > 0 },
      { to: 'FEED', weight: 0.80 },
    ],
  },
  VIEW: {
    pauseAfter: [0.2, 1.0],
    edges: NORMAL_GRAPH.VIEW.edges,
  },
  CREATE: {
    pauseBefore: [0.2, 1.0],
    edges: NORMAL_GRAPH.CREATE.edges,
  },
};

/**
 * Evaluates valid outgoing edges, normalizes weights if a guard blocks an edge,
 * executes any transition hook, and returns the next state.
 */
export function nextState(graph: MarkovGraph, ctx: VuContext): StateName {
  const node = graph[ctx.state];
  const validEdges = node.edges.filter((e) => !e.guard || e.guard(ctx));

  const totalWeight = validEdges.reduce((sum, e) => sum + e.weight, 0);
  let roll = Math.random() * totalWeight;

  for (const edge of validEdges) {
    roll -= edge.weight;
    if (roll <= 0) {
      edge.onTransition?.(ctx);
      return edge.to;
    }
  }

  const fallback = validEdges[validEdges.length - 1];
  if (!fallback) {
    throw new Error(`No valid outgoing edges for state: ${ctx.state}`);
  }
  fallback.onTransition?.(ctx);
  return fallback.to;
}