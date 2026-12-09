#import "MMIndexStore.h"
#import <Accelerate/Accelerate.h>

@implementation MMIndexStore {
    float *_vecs;      // N * dim 行优先
    float *_norms;     // 每个向量的 L2 范数，预计算
    NSUInteger _count;
    NSUInteger _dim;
}

+ (instancetype)shared {
    static MMIndexStore *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[self alloc] init]; });
    return s;
}

- (BOOL)isLoaded { return _vecs && _count > 0; }
- (NSUInteger)indexDim { return _dim; }

- (BOOL)loadIndexAtPath:(NSString *)path dim:(NSUInteger)dim {
    [self clear];
    if (!path.length) return NO;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data || data.length < sizeof(float)) return NO;

    // 未指定维度则按常见值探测；index.bin 是裸 float 向量，需行数整除
    if (dim == 0) {
        NSUInteger guesses[] = {256, 768, 512, 128, 80};
        for (NSUInteger g = 0; g < sizeof(guesses)/sizeof(guesses[0]); g++) {
            if (data.length % (guesses[g] * sizeof(float)) == 0) { dim = guesses[g]; break; }
        }
    }
    if (!dim || data.length < dim * sizeof(float)) return NO;

    NSUInteger n = data.length / (dim * sizeof(float));
    _dim = dim;
    _count = n;
    _vecs = (float *)malloc(data.length);
    memcpy(_vecs, data.bytes, data.length);

    _norms = (float *)calloc(n, sizeof(float));
    for (NSUInteger i = 0; i < n; i++) {
        vDSP_dotpr(_vecs + i * dim, 1, _vecs + i * dim, 1, &_norms[i], dim);
        _norms[i] = sqrtf(_norms[i]);
    }
    NSLog(@"[MicMask] index loaded: %lu vectors x %lu dim", (unsigned long)n, (unsigned long)dim);
    return YES;
}

- (void)clear {
    free(_vecs); _vecs = NULL;
    free(_norms); _norms = NULL;
    _count = 0; _dim = 0;
}

// 余弦相似度取 top-1。暴力搜索 O(N*dim)，index 通常几万条、dim=256，
// 用 vDSP 点积 + 预计算范数加速；真机若仍慢可换 faiss 或降采样索引。
- (void)retrieveFeature:(const float *)feat dim:(NSUInteger)queryDim blend:(float)blend output:(float *)out {
    if (out != feat) memcpy(out, feat, queryDim * sizeof(float));
    if (blend <= 0 || !self.isLoaded) return;

    // 用交集维度做相似度：hubert 768 维、index 256 维时取前 256 维
    NSUInteger k = MIN(queryDim, _dim);
    float qnorm = 0;
    vDSP_dotpr(feat, 1, feat, 1, &qnorm, k);
    qnorm = sqrtf(qnorm);
    if (qnorm < 1e-6f) return;

    NSUInteger best = 0;
    float bestSim = -FLT_MAX;
    for (NSUInteger i = 0; i < _count; i++) {
        float dot = 0;
        vDSP_dotpr(feat, 1, _vecs + i * _dim, 1, &dot, k);
        float denom = qnorm * _norms[i];
        float sim = denom > 1e-6f ? dot / denom : -FLT_MAX;
        if (sim > bestSim) { bestSim = sim; best = i; }
    }

    // 混合回前 k 维，其余保持原特征值
    const float *near = _vecs + best * _dim;
    for (NSUInteger d = 0; d < k; d++) {
        out[d] = feat[d] * (1.0f - blend) + near[d] * blend;
    }
}

- (void)dealloc { [self clear]; }
@end
