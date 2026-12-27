#import "WatchRadio.h"
@import ConnectIQ;

@interface WatchRadio () <IQUIOverrideDelegate, IQDeviceEventDelegate, IQAppMessageDelegate>
@property (nonatomic, strong) ConnectIQ *sdk;
@property (nonatomic, strong) IQDevice *selected;
@property (nonatomic, assign) BOOL ready;
@property (nonatomic, assign) BOOL observing;
@property (nonatomic, assign) NSUInteger epoch;
@property (nonatomic, copy) NSArray<IQDevice *> *choices;
@property (nonatomic, strong) NSMutableDictionary<NSUUID *, IQApp *> *apps;
@end

@implementation WatchRadio

- (void)prepare {
    if (self.sdk) { return; }
    self.sdk = [ConnectIQ sharedInstance];
    [self.sdk initializeWithUrlScheme:@"fieldpin-ciq"
                  uiOverrideDelegate:self
          stateRestorationIdentifier:@"com.bradleyseanf.fieldpin.radio"];
}

- (void)choose {
    [self prepare];
    self.choices = @[];
    [self.sdk showConnectIQDeviceSelection];
}

- (NSArray<NSString *> *)candidates:(NSURL *)callback {
    [self prepare];
    if (![callback.scheme.lowercaseString isEqualToString:@"fieldpin-ciq"] ||
        callback.absoluteString.length > 32768) { return @[]; }
    NSMutableArray *names = [NSMutableArray array];
    NSMutableArray *valid = [NSMutableArray array];
    @try {
        for (IQDevice *device in [self.sdk parseDeviceSelectionResponseFromURL:callback]) {
            if (![device isKindOfClass:IQDevice.class] || ![device.uuid isKindOfClass:NSUUID.class] ||
                ![device.modelName isKindOfClass:NSString.class] || !device.modelName.length ||
                device.modelName.length > 80 || device.friendlyName.length > 80) { continue; }
            NSString *label = device.friendlyName.length ? device.friendlyName : device.modelName;
            [names addObject:label];
            [valid addObject:device];
            if (names.count >= 12) { break; }
        }
    } @catch (__unused NSException *exception) {
        self.choices = @[];
        return @[];
    }
    self.choices = valid;
    return names;
}

- (NSData *)archiveCandidate:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.choices.count) { return nil; }
    return [NSKeyedArchiver archivedDataWithRootObject:self.choices[index]
                               requiringSecureCoding:YES error:nil];
}

- (BOOL)bind:(NSData *)deviceData applications:(NSArray<NSUUID *> *)apps {
    NSError *error = nil;
    IQDevice *device = [NSKeyedUnarchiver unarchivedObjectOfClass:IQDevice.class fromData:deviceData error:&error];
    if (error || !device.uuid) { return NO; }
    [self prepare];
    [self clear];
    self.selected = device;
    self.apps = [NSMutableDictionary dictionary];
    [self.sdk registerForDeviceEvents:device delegate:self];
    for (NSUUID *appID in apps) {
        NSDictionary *listings = [NSBundle.mainBundle objectForInfoDictionaryKey:@"WatchStoreIDs"];
        NSString *value = listings[appID.UUIDString.lowercaseString];
        NSUUID *storeID = value ? [[NSUUID alloc] initWithUUIDString:value] : nil;
        IQApp *app = [IQApp appWithUUID:appID storeUuid:(storeID ?: appID) device:device];
        self.apps[appID] = app;
    }
    [self waitForDiscovery];
    return YES;
}

// A link-level connection can precede service discovery. For restored links,
// the SDK may have finished discovery before a new delegate was installed.
// A valid status response is independent proof the app service is ready.
- (void)waitForDiscovery {
    NSUInteger epoch = self.epoch;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (epoch != self.epoch || self.ready || !self.selected ||
            [self.sdk getDeviceStatus:self.selected] != IQDeviceStatus_Connected) { return; }
        IQApp *first = self.apps.allValues.firstObject;
        if (!first) { return; }
        [self.sdk getAppStatus:first completion:^(IQAppStatus *status) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (status && epoch == self.epoch && !self.ready) {
                    [self markReady:first.device];
                }
            });
        }];
    });
}

- (void)markReady:(IQDevice *)device {
    if (![self.selected.uuid isEqual:device.uuid]) { return; }
    self.ready = YES;
    if (!self.observing) {
        for (IQApp *app in self.apps.allValues) {
            [self.sdk registerForAppMessages:app delegate:self];
        }
        self.observing = YES;
    }
    if (self.connectionChanged) { self.connectionChanged(self.connected); }
}

- (NSString *)model {
    return self.selected.friendlyName.length ? self.selected.friendlyName : self.selected.modelName;
}

- (BOOL)connected {
    return self.ready && self.selected && [self.sdk getDeviceStatus:self.selected] == IQDeviceStatus_Connected;
}

- (void)clear {
    self.epoch++;
    self.ready = NO;
    self.observing = NO;
    [self.sdk unregisterForAllAppMessages:self];
    [self.sdk unregisterForAllDeviceEvents:self];
    self.selected = nil;
    self.choices = @[];
    [self.apps removeAllObjects];
}

- (void)probe:(NSUUID *)appID completion:(void (^)(NSInteger))completion {
    IQApp *app = self.apps[appID];
    if (!app || !self.connected) { completion(-1); return; }
    NSUInteger epoch = self.epoch;
    [self.sdk getAppStatus:app completion:^(IQAppStatus *status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(epoch != self.epoch || !status ? -1 : (status.isInstalled ? 1 : 0));
        });
    }];
}

- (void)openWatchApp:(NSUUID *)appID completion:(void (^)(BOOL))completion {
    IQApp *app = self.apps[appID];
    if (!app || !self.connected) { completion(NO); return; }
    NSUInteger epoch = self.epoch;
    [self.sdk openAppRequest:app completion:^(IQSendMessageResult result) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(epoch == self.epoch && (result == IQSendMessageResult_Success ||
                                              result == IQSendMessageResult_Failure_AppAlreadyRunning));
        });
    }];
}

- (void)send:(NSDictionary *)packet app:(NSUUID *)appID transient:(BOOL)transient completion:(void (^)(BOOL))completion {
    IQApp *app = self.apps[appID];
    if (!app || !self.connected) { completion(NO); return; }
    IQSendMessageProgress progress = nil;
#if FIELD_RADIO_CHECK
    // The development build measures only size, duration and delivery code.
    // Never write the image, a wall-clock timestamp, a key or a device ID.
    BOOL preview = packet[@"jpg"] != nil;
    BOOL binary = [packet[@"jpg"] isKindOfClass:NSData.class];
    __block uint32_t size = 0;
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    if (preview) {
        progress = ^(uint32_t sent, uint32_t total) {
            dispatch_async(dispatch_get_main_queue(), ^{ size = total; });
        };
    }
#endif
    @try {
        [self.sdk sendMessage:packet toApp:app progress:progress completion:^(IQSendMessageResult result) {
            dispatch_async(dispatch_get_main_queue(), ^{
#if FIELD_RADIO_CHECK
                if (preview) {
                    int elapsed = (int)((CFAbsoluteTimeGetCurrent() - start) * 1000);
                    [self measureBytes:size binary:binary elapsed:elapsed result:result];
                }
#endif
                completion(result == IQSendMessageResult_Success);
            });
        } isTransient:transient];
    } @catch (__unused NSException *exception) {
        // The watch can renegotiate the wire format. Never replay an action.
        completion(NO);
    }
}

#if FIELD_RADIO_CHECK
- (void)measureBytes:(uint32_t)size binary:(BOOL)binary elapsed:(int)elapsed result:(NSInteger)result {
    if (size > 8192 || elapsed < 0 || elapsed > 60000) { return; }
    NSURL *cache = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    if (!cache) { return; }
    NSURL *file = [cache URLByAppendingPathComponent:@"PreviewDelivery.txt"];
    NSString *prior = [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil] ?: @"";
    if (prior.length > 6144) { prior = [prior substringFromIndex:prior.length - 6144]; }
    NSString *line = [NSString stringWithFormat:@"%@%d %u %d %ld\n", prior, binary ? 1 : 0, size, elapsed, (long)result];
    [[line dataUsingEncoding:NSUTF8StringEncoding] writeToURL:file
        options:NSDataWritingAtomic | NSDataWritingFileProtectionComplete error:nil];
}
#endif

- (void)needsToInstallConnectMobile {
    dispatch_async(dispatch_get_main_queue(), ^{ if (self.installRequired) { self.installRequired(); } });
}

- (void)deviceStatusChanged:(IQDevice *)device status:(IQDeviceStatus)status {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self.selected.uuid isEqual:device.uuid]) { return; }
        if (status == IQDeviceStatus_Connected) {
            if (!self.ready) { [self waitForDiscovery]; }
            else if (self.connectionChanged) { self.connectionChanged(self.connected); }
        } else {
            self.epoch++;
            self.ready = NO;
            if (self.observing) { [self.sdk unregisterForAllAppMessages:self]; }
            self.observing = NO;
            if (self.connectionChanged) { self.connectionChanged(NO); }
        }
    });
}

- (void)deviceCharacteristicsDiscovered:(IQDevice *)device {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self markReady:device];
    });
}

- (void)receivedMessage:(id)message fromApp:(IQApp *)app {
    if ([message isKindOfClass:NSArray.class] && [(NSArray *)message count] == 1) {
        message = [(NSArray *)message firstObject];
    }
    if (![message isKindOfClass:NSDictionary.class]) { return; }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self.selected.uuid isEqual:app.device.uuid] || !self.apps[app.uuid]) { return; }
        if (self.messageReceived) { self.messageReceived(app.uuid, message); }
    });
}
@end
