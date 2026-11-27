import http from 'k6/http';
import { check } from 'k6';
import { Counter } from 'k6/metrics';
import { PostItem, StateName, VuContext } from './Definitions/types';

const BASE_URL = __ENV.BASE_URL || 'http://localhost:8080';
const REACTIONS = ['like', 'love', 'haha', 'wow', 'sad', 'angry'] as const;

const counters = {
  feed: new Counter('action_feed'),
  post_get: new Counter('action_post_get'),
  react: new Counter('action_react'),
  post_create: new Counter('action_post_create'),
};

const pick = <T>(arr: readonly T[]): T => arr[Math.floor(Math.random() * arr.length)]!;

export const STATE_ACTIONS: Partial<Record<StateName, (ctx: VuContext) => void>> = {
  FEED(ctx) {
    const url = `${BASE_URL}/feed?limit=20${ctx.cursor ? `&cursor=${ctx.cursor}` : ''}`;
    const res = http.get(url, {
      headers: { 'X-User-Id': ctx.userId },
      tags: { name: 'feed' },
    });
    counters.feed.add(1);

    if (check(res, { 'feed 200': (r) => r.status === 200 })) {
      const body = res.json() as { items?: PostItem[]; next_cursor?: string | null };
      ctx.feedItems = Array.isArray(body?.items) ? body.items : [];
      ctx.cursor = body?.next_cursor ?? null;
    }
  },

  VIEW(ctx) {
    const post = pick(ctx.feedItems);
    ctx.currentPostId = post.id;

    const res = http.get(`${BASE_URL}/posts/${ctx.currentPostId}`, {
      headers: { 'X-User-Id': ctx.userId },
      tags: { name: 'post_get' },
    });
    counters.post_get.add(1);
    check(res, { 'post_get 200': (r) => r.status === 200 });
  },

  REACT(ctx) {
    if (ctx.currentPostId === null) return;
    const attempts = ctx.isHeavy ? 3 : 1;

    for (let i = 0; i < attempts; i++) {
      if (!ctx.isHeavy && ctx.likedPostIds.has(ctx.currentPostId)) break;

      const res = http.post(
        `${BASE_URL}/posts/${ctx.currentPostId}`,
        JSON.stringify({ type: pick(REACTIONS) }),
        {
          headers: { 'Content-Type': 'application/json', 'X-User-Id': ctx.userId },
          tags: { name: 'react' },
        }
      );
      counters.react.add(1);
      if (check(res, { 'react 200': (r) => r.status === 200 })) {
        ctx.likedPostIds.add(ctx.currentPostId);
      }
    }
  },

  CREATE(ctx) {
    const res = http.post(
      `${BASE_URL}/posts`,
      JSON.stringify({ content: `Post VU${__VU} user${ctx.userId} - ${Date.now()}` }),
      {
        headers: { 'Content-Type': 'application/json', 'X-User-Id': ctx.userId },
        tags: { name: 'post_create' },
      }
    );
    counters.post_create.add(1);
    check(res, { 'post_create 201': (r) => r.status === 201 });
  },
};