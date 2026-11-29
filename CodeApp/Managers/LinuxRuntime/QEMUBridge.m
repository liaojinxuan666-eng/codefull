//
//  QEMUBridge.m
//  Code
//

#import "QEMUBridge.h"
#import <dlfcn.h>
#import <pthread.h>

typedef void (*qemu_init_fn)(int argc, char **argv);
typedef int (*qemu_main_loop_fn)(void);
typedef void (*qemu_cleanup_fn)(void);
typedef int (*qemu_legacy_main_fn)(int argc, char **argv);

static void *gQEMUHandle = NULL;
static NSString *gLoadedPath = nil;
static qemu_init_fn gQemuInit = NULL;
static qemu_main_loop_fn gQemuMainLoop = NULL;
static qemu_cleanup_fn gQemuCleanup = NULL;
static qemu_legacy_main_fn gQemuLegacyMain = NULL;

@interface QEMUBridge ()
@property (nonatomic, assign, readwrite) BOOL isRunning;
@property (nonatomic, strong, nullable) NSThread *vmThread;
@end

@implementation QEMUBridge

+ (void)ensureFrameworkLoaded {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *frameworksDir = [[NSBundle mainBundle] privateFrameworksPath];
        NSArray<NSString *> *candidates = @[
            [frameworksDir stringByAppendingPathComponent:@"qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu"],
            [frameworksDir stringByAppendingPathComponent:@"QEMUKit.framework/QEMUKit"],
            [frameworksDir stringByAppendingPathComponent:@"libqemu-aarch64-softmmu.dylib"],
        ];

        for (NSString *path in candidates) {
            if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
                void *handle = dlopen(path.UTF8String, RTLD_NOW | RTLD_LOCAL);
                if (handle != NULL) {
                    gQEMUHandle = handle;
                    gLoadedPath = path;
                    break;
                }
            }
        }

        // Also probe RTLD_DEFAULT in case QEMU was statically linked into the app binary.
        void *lookupHandle = gQEMUHandle != NULL ? gQEMUHandle : RTLD_DEFAULT;

        gQemuInit = (qemu_init_fn)dlsym(lookupHandle, "qemu_init");
        gQemuMainLoop = (qemu_main_loop_fn)dlsym(lookupHandle, "qemu_main_loop");
        gQemuCleanup = (qemu_cleanup_fn)dlsym(lookupHandle, "qemu_cleanup");

        if (!gQemuInit || !gQemuMainLoop) {
            gQemuLegacyMain = (qemu_legacy_main_fn)dlsym(lookupHandle, "qemu_system_aarch64_main");
            if (!gQemuLegacyMain) {
                gQemuLegacyMain = (qemu_legacy_main_fn)dlsym(lookupHandle, "qemu_main");
            }
        }
    });
}

+ (BOOL)isFrameworkAvailable {
    [self ensureFrameworkLoaded];
    return (gQemuInit != NULL && gQemuMainLoop != NULL) || (gQemuLegacyMain != NULL);
}

+ (NSString *)loadedFrameworkPath {
    [self ensureFrameworkLoaded];
    return gLoadedPath;
}

- (BOOL)startWithArguments:(NSArray<NSString *> *)arguments
                    onLog:(QEMULogCallback)onLog
                   onExit:(QEMUExitCallback)onExit
                    error:(NSError *__autoreleasing  _Nullable *)error {
    if (self.isRunning) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.thebaselab.code.qemu"
                                         code:1001
                                     userInfo:@{NSLocalizedDescriptionKey: @"QEMU VM is already running."}];
        }
        return NO;
    }

    if (![QEMUBridge isFrameworkAvailable]) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.thebaselab.code.qemu"
                                         code:1002
                                     userInfo:@{
                NSLocalizedDescriptionKey:
                    @"qemu-aarch64-softmmu.framework is not embedded in this build. Run Scripts/downloadQEMUFrameworks.sh on macOS and embed it in Xcode."
            }];
        }
        return NO;
    }

    self.isRunning = YES;
    NSArray<NSString *> *argsCopy = [arguments copy];

    self.vmThread = [[NSThread alloc] initWithBlock:^{
        int argc = (int)argsCopy.count;
        char **argv = (char **)calloc((size_t)argc + 1, sizeof(char *));
        for (int i = 0; i < argc; i++) {
            argv[i] = strdup(argsCopy[(NSUInteger)i].UTF8String);
        }

        if (onLog) {
            onLog([NSString stringWithFormat:@"[QEMU] Starting with %d args...", argc]);
        }

        int exitCode = 0;
        if (gQemuInit && gQemuMainLoop) {
            gQemuInit(argc, argv);
            exitCode = gQemuMainLoop();
            if (gQemuCleanup) {
                gQemuCleanup();
            }
        } else if (gQemuLegacyMain) {
            exitCode = gQemuLegacyMain(argc, argv);
        }

        for (int i = 0; i < argc; i++) {
            free(argv[i]);
        }
        free(argv);

        self.isRunning = NO;
        if (onExit) {
            onExit(exitCode);
        }
    }];

    // QEMU TCG requires a larger stack than default iOS background threads.
    self.vmThread.stackSize = 8 * 1024 * 1024;
    self.vmThread.name = @"com.thebaselab.code.qemu-aarch64";
    self.vmThread.qualityOfService = NSQualityOfServiceUserInitiated;
    [self.vmThread start];

    return YES;
}

- (void)stop {
    if (!self.isRunning) {
        return;
    }
    // QEMU's clean shutdown is triggered via QMP/monitor or guest poweroff over serial.
    // The Swift engine issues `poweroff` / QMP `quit` before tearing down sockets.
    self.isRunning = NO;
}

@end
