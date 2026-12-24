#import "PulsrPeripheralFactory.h"

/// The initialisers exactly as CoreBluetooth declares them for iOS. Messaging through these protocols skips
/// the watchOS availability check while ARC still applies the init-family ownership rules.
@protocol PulsrPeripheralManagerInit
- (nullable id)initWithDelegate:(nullable id<CBPeripheralManagerDelegate>)delegate
                          queue:(nullable dispatch_queue_t)queue
                        options:(nullable NSDictionary<NSString *, id> *)options;
@end

@protocol PulsrMutableServiceInit
- (nullable id)initWithType:(CBUUID *)UUID primary:(BOOL)isPrimary;
@end

@protocol PulsrMutableCharacteristicInit
- (nullable id)initWithType:(CBUUID *)UUID
                 properties:(CBCharacteristicProperties)properties
                      value:(nullable NSData *)value
                permissions:(CBAttributePermissions)permissions;
@end

static NSError *PulsrPeripheralError(NSString *message) {
    return [NSError errorWithDomain:@"dev.rudek.pulsr.peripheral"
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey : message}];
}

static id _Nullable PulsrCreate(Class cls, SEL initialiser, NSError **error, id _Nullable (^create)(void)) {
    NSString *name = [NSString stringWithFormat:@"-[%@ %@]", cls, NSStringFromSelector(initialiser)];
    if (![cls instancesRespondToSelector:initialiser]) {
        if (error) *error = PulsrPeripheralError([name stringByAppendingString:@" missing"]);
        return nil;
    }
    @try {
        id object = create();
        if (!object && error) *error = PulsrPeripheralError([name stringByAppendingString:@" returned nil"]);
        return object;
    } @catch (NSException *exception) {
        if (error) *error = PulsrPeripheralError([NSString stringWithFormat:@"%@: %@", exception.name, exception.reason]);
        return nil;
    }
}

static BOOL PulsrPerform(NSError **error, void (^action)(void)) {
    @try {
        action();
        return YES;
    } @catch (NSException *exception) {
        if (error) *error = PulsrPeripheralError([NSString stringWithFormat:@"%@: %@", exception.name, exception.reason]);
        return NO;
    }
}

@implementation PulsrPeripheralFactory

+ (CBPeripheralManager *)managerWithDelegate:(id<CBPeripheralManagerDelegate>)delegate
                                       queue:(dispatch_queue_t)queue
                                       error:(NSError **)error {
    return PulsrCreate(CBPeripheralManager.class, @selector(initWithDelegate:queue:options:), error, ^id {
        return [(id<PulsrPeripheralManagerInit>)[CBPeripheralManager alloc] initWithDelegate:delegate
                                                                                       queue:queue
                                                                                     options:nil];
    });
}

+ (CBMutableService *)primaryServiceWithType:(CBUUID *)type
                             characteristics:(NSArray<CBMutableCharacteristic *> *)characteristics
                                       error:(NSError **)error {
    return PulsrCreate(CBMutableService.class, @selector(initWithType:primary:), error, ^id {
        CBMutableService *service = (id)[(id<PulsrMutableServiceInit>)[CBMutableService alloc] initWithType:type
                                                                                                   primary:YES];
        service.characteristics = characteristics;
        return service;
    });
}

+ (CBMutableCharacteristic *)characteristicWithType:(CBUUID *)type
                                         properties:(CBCharacteristicProperties)properties
                                              value:(NSData *)value
                                        permissions:(CBAttributePermissions)permissions
                                              error:(NSError **)error {
    return PulsrCreate(CBMutableCharacteristic.class, @selector(initWithType:properties:value:permissions:), error, ^id {
        return [(id<PulsrMutableCharacteristicInit>)[CBMutableCharacteristic alloc] initWithType:type
                                                                                      properties:properties
                                                                                           value:value
                                                                                     permissions:permissions];
    });
}

+ (BOOL)addService:(CBMutableService *)service toManager:(CBPeripheralManager *)manager error:(NSError **)error {
    return PulsrPerform(error, ^{
        [manager addService:service];
    });
}

+ (BOOL)startAdvertising:(NSDictionary<NSString *, id> *)advertisement
               onManager:(CBPeripheralManager *)manager
                   error:(NSError **)error {
    return PulsrPerform(error, ^{
        [manager startAdvertising:advertisement];
    });
}

@end
