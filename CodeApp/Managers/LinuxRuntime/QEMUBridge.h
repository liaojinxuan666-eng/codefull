//
//  QEMUBridge.h
//  Code
//
//  Dynamic C/Obj-C bridge to an embedded QEMU aarch64 XCFramework
//  (e.g. qemu-aarch64-softmmu.framework from UTM/QEMUKit).
//  Uses dlopen/dlsym so the Xcode project compiles cleanly even before
//  the binary QEMU framework is downloaded into Resources/QEMU.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^QEMULogCallback)(NSString *line);
typedef void (^QEMUExitCallback)(int exitCode);

@interface QEMUBridge : NSObject

@property (class, readonly) BOOL isFrameworkAvailable;
@property (class, readonly, nullable) NSString *loadedFrameworkPath;

@property (nonatomic, readonly) BOOL isRunning;

- (BOOL)startWithArguments:(NSArray<NSString *> *)arguments
                    onLog:(nullable QEMULogCallback)onLog
                   onExit:(nullable QEMUExitCallback)onExit
                    error:(NSError * _Nullable * _Nullable)error;

- (void)stop;

@end

NS_ASSUME_NONNULL_END
