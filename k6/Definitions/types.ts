export type StateName = 'FEED' | 'VIEW' | 'REACT' | 'BRANCHE' | 'CREATE';

export interface TransitionEdge {
  to: StateName;
  weight: number;
  guard?: (ctx: VuContext) => boolean; // e.g., only VIEW if feed has items
  onTransition?: (ctx: VuContext) => void; // e.g., reset cursor on BRANCHE -> FEED
}

export interface StateNode {
  pauseBefore?: [number, number]; // [min, max] seconds before HTTP call (e.g., CREATE)
  pauseAfter?: [number, number];  // [min, max] seconds after HTTP call (e.g., FEED, VIEW)
  edges: TransitionEdge[];
}

export type MarkovGraph = Record<StateName, StateNode>;

export interface PostItem {
  id: number | string;
}

export interface VuContext {
  state: StateName;
  userId: string;
  isHeavy: boolean;
  feedItems: PostItem[];
  cursor: string | null;
  currentPostId: number | string | null;
  likedPostIds: Set<number | string>;
}