#import <CoreBluetooth/CoreBluetooth.h>

NS_ASSUME_NONNULL_BEGIN

/// Creates the CoreBluetooth peripheral-role objects whose public initialisers the watchOS SDK marks
/// `API_UNAVAILABLE(watchos)`. Missing initialisers, nil results and Objective-C exceptions become errors.
@interface PulsrPeripheralFactory : NSObject

+ (nullable CBPeripheralManager *)managerWithDelegate:(id<CBPeripheralManagerDelegate>)delegate
                                                queue:(dispatch_queue_t)queue
                                                error:(NSError **)error
    NS_SWIFT_NAME(makeManager(delegate:queue:));

+ (nullable CBMutableService *)primaryServiceWithType:(CBUUID *)type
                                      characteristics:(NSArray<CBMutableCharacteristic *> *)characteristics
                                                error:(NSError **)error
    NS_SWIFT_NAME(makePrimaryService(type:characteristics:));

+ (nullable CBMutableCharacteristic *)characteristicWithType:(CBUUID *)type
                                                  properties:(CBCharacteristicProperties)properties
                                                       value:(nullable NSData *)value
                                                 permissions:(CBAttributePermissions)permissions
                                                       error:(NSError **)error
    NS_SWIFT_NAME(makeCharacteristic(type:properties:value:permissions:));

+ (BOOL)addService:(CBMutableService *)service
         toManager:(CBPeripheralManager *)manager
             error:(NSError **)error
    NS_SWIFT_NAME(add(_:to:));

+ (BOOL)startAdvertising:(NSDictionary<NSString *, id> *)advertisement
               onManager:(CBPeripheralManager *)manager
                   error:(NSError **)error
    NS_SWIFT_NAME(startAdvertising(_:on:));

- (instancetype)init NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
