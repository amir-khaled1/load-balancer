#ifndef LB_MODEL_H
#define LB_MODEL_H

#include "lb_config.h"

#define LB_MAX_RING_CAPACITY 256
#define LB_PEER_ID_MAX       128

typedef struct {
    double     n;
    double     latency_ms;
    ngx_uint_t healthy;
    ngx_msec_t ts_ms;
} lb_sample_t;

typedef struct {
    char        peer_id[LB_PEER_ID_MAX];
    ngx_str_t   name;
    lb_sample_t samples[LB_MAX_RING_CAPACITY];
    ngx_uint_t  head;
    ngx_uint_t  count;

    ngx_uint_t  window_reqs;
    ngx_msec_t  last_eval_ms;

    ngx_uint_t  cold_start_done;
    double      alpha_ms;
    double      beta_ms_per_unit;
    ngx_uint_t  has_baseline;

    ngx_uint_t  in_flight;
    ngx_uint_t  healthy_peer;
    ngx_uint_t  total_reqs;
    ngx_uint_t  total_rejected;
} lb_backend_t;

void   lb_model_push_sample(lb_backend_t *b, const lb_policy_cfg_t *cfg,
                            double n, double latency_ms, ngx_uint_t healthy, ngx_msec_t now_ms);
void   lb_model_evaluate(lb_backend_t *b, const lb_policy_cfg_t *cfg, ngx_msec_t now_ms,
                         ngx_log_t *log, ngx_uint_t b_idx);
double lb_model_predict_ms(const lb_backend_t *b, const lb_policy_cfg_t *cfg, double n);
double lb_model_effective_cost_ms(const lb_backend_t *b, const lb_policy_cfg_t *cfg, double n);

#endif