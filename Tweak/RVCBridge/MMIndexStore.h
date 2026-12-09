#import <Foundation/Foundation.h>

// 轻量特征检索：加载 index.bin（N×dim 的 float 向量，行优先），
// 用余弦相似度取 top-1，按 blend 混合回原特征。替代 faiss，避免引入重型依赖。
@interface MMIndexStore : NSObject

+ (instancetype)shared;

// dim 传 0 则自动探测（按 256/768/512/128 整除文件大小）
- (BOOL)loadIndexAtPath:(NSString *)path dim:(NSUInteger)dim;
- (void)clear;
- (BOOL)isLoaded;
- (NSUInteger)indexDim;

// feat/out 长度均为 queryDim；内部按 min(queryDim,indexDim) 维检索。
// 调用方先把 feat 拷进 out，index 维度不足的部分保持原值。
- (void)retrieveFeature:(const float *)feat dim:(NSUInteger)queryDim blend:(float)blend output:(float *)out;

@end
