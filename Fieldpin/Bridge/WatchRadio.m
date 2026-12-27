#import "WatchRadio.h"
@import ConnectIQ;

@interface WatchRadio () <IQUIOverrideDelegate, IQDeviceEventDelegate, IQAppMessageDelegate>
@property (nonatomic, strong) ConnectIQ *sdk;
@property (nonatomic, strong) IQDevice *selected;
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
    if (!self.sdk || ![callback.scheme.lowercaseString isEqualToString:@"fieldpin-ciq"] ||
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
        // Local installations use the manifest UUID. No store page is opened.
        IQApp *app = [IQApp appWithUUID:appID storeUuid:appID device:device];
        self.apps[appID] = app;
        [self.sdk registerForAppMessages:app delegate:self];
    }
    return YES;
}

- (NSString *)model { return self.selected.modelName; }

- (BOOL)connected {
    return self.selected && [self.sdk getDeviceStatus:self.selected] == IQDeviceStatus_Connected;
}

- (void)clear {
    [self.sdk unregisterForAllAppMessages:self];
    [self.sdk unregisterForAllDeviceEvents:self];
    self.selected = nil;
    self.choices = @[];
    [self.apps removeAllObjects];
}

- (void)send:(NSDictionary *)packet app:(NSUUID *)appID transient:(BOOL)transient completion:(void (^)(BOOL))completion {
    IQApp *app = self.apps[appID];
    if (!app || !self.connected) { completion(NO); return; }
    [self.sdk sendMessage:packet toApp:app progress:nil completion:^(IQSendMessageResult result) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(result == IQSendMessageResult_Success); });
    } isTransient:transient];
}

- (void)needsToInstallConnectMobile {
    dispatch_async(dispatch_get_main_queue(), ^{ if (self.installRequired) { self.installRequired(); } });
}

- (void)deviceStatusChanged:(IQDevice *)device status:(IQDeviceStatus)status {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.connectionChanged && [self.selected.uuid isEqual:device.uuid]) {
            self.connectionChanged(status == IQDeviceStatus_Connected);
        }
    });
}

- (void)deviceCharacteristicsDiscovered:(IQDevice *)device {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.connectionChanged && [self.selected.uuid isEqual:device.uuid]) {
            self.connectionChanged(self.connected);
        }
    });
}

- (void)receivedMessage:(id)message fromApp:(IQApp *)app {
    if (![message isKindOfClass:NSDictionary.class]) { return; }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self.selected.uuid isEqual:app.device.uuid] || !self.apps[app.uuid]) { return; }
        if (self.messageReceived) { self.messageReceived(app.uuid, message); }
    });
}
@end
