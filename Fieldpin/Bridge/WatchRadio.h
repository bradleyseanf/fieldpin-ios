#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
/// The sole interface to Garmin's binary SDK. No watch is selected by a URL alone.
@interface WatchRadio : NSObject
@property (nonatomic, copy, nullable) void (^connectionChanged)(BOOL);
@property (nonatomic, copy, nullable) void (^installRequired)(void);
@property (nonatomic, copy, nullable) void (^messageReceived)(NSUUID *, NSDictionary *);
@property (nonatomic, readonly, nullable) NSString *model;
@property (nonatomic, readonly) BOOL connected;
- (void)choose;
- (NSArray<NSString *> *)candidates:(NSURL *)callback;
- (nullable NSData *)archiveCandidate:(NSInteger)index;
- (BOOL)bind:(NSData *)deviceData applications:(NSArray<NSUUID *> *)apps;
- (void)clear;
- (void)probe:(NSUUID *)appID completion:(void (^)(NSInteger))completion;
- (void)openWatchApp:(NSUUID *)appID completion:(void (^)(BOOL))completion;
- (void)send:(NSDictionary *)packet app:(NSUUID *)appID transient:(BOOL)transient completion:(void (^)(BOOL))completion;
@end
NS_ASSUME_NONNULL_END
