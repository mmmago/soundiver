#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// A VST3 effect hosted in the app: its processor, its controller and its window.
/// Made, prepared, saved and closed on the main thread. `process` is for the audio thread.
#ifdef SD_BUNDLE
// In our own plug-ins, a name for each: a DAW can load several, and Objective-C only has one place for them all.
#define SD_TEXT_(name) #name
#define SD_TEXT(name) SD_TEXT_(name)
__attribute__((objc_runtime_name("SDVST3Plugin_" SD_TEXT(SD_BUNDLE))))
#endif
@interface SDVST3Plugin : NSObject

/// What the factory of a bundle has, one dictionary per class: classID (32 hex digits), name, vendor, category, subCategories ("Fx|Reverb").
/// Loads the bundle's code: the app only does it in the scanner, a process of its own.
+ (nullable NSArray<NSDictionary<NSString *, NSString *> *> *)classesInBundleAtPath:(NSString *)path error:(NSError **)error;

/// The numbers of channels (1 to 6, and 8) an effect takes, in and out alike: what its processor accepts, without its window.
/// Also only in the scanner.
+ (nullable NSArray<NSNumber *> *)channelCountsOfClass:(NSString *)classID inBundleAtPath:(NSString *)path error:(NSError **)error;

/// nil classID takes the first effect of the bundle.
- (nullable instancetype)initWithBundleAtPath:(NSString *)path classID:(nullable NSString *)classID error:(NSError **)error;
- (instancetype)init NS_UNAVAILABLE;

@property (readonly, copy) NSString *name;
@property (readonly, copy) NSString *classID;

/// `arrangement` is a VST3 speaker arrangement of `channels` speakers. Fails when the plugin can't take them.
- (BOOL)prepareWithSampleRate:(double)sampleRate channels:(NSInteger)channels arrangement:(uint64_t)arrangement
                maximumFrames:(NSInteger)maximumFrames offline:(BOOL)offline error:(NSError **)error;
/// In place, at most `maximumFrames`. The sound goes through untouched while the plugin is busy with something else.
- (void)process:(float *_Nonnull *_Nonnull)channels count:(NSInteger)count frames:(NSInteger)frames;
/// Forgets what it was still sounding, such as a reverb's tail.
- (void)reset;

/// In frames.
@property (readonly) NSInteger latency;
/// In frames. NSIntegerMax when it can sound forever.
@property (readonly) NSInteger tail;

/// The parameters that can be automated, in the plugin's order.
- (void)enumerateParameters:(void (NS_NOESCAPE ^)(uint32_t parameter, NSString *name))block;
/// From 0 to 1, as every value of a parameter.
- (double)valueOfParameter:(uint32_t)parameter;
- (void)setValue:(double)value ofParameter:(uint32_t)parameter;
/// In its window only.
- (void)showValue:(double)value ofParameter:(uint32_t)parameter;
/// The same on the audio thread, for the next `process`. The plugin's window isn't told.
- (void)moveParameter:(uint32_t)parameter to:(double)value;
/// Told on the main thread each parameter changed in the plugin's window.
@property (nullable, copy) void (^parameterTouched)(uint32_t parameter);

/// The processor's and the controller's state, with every change made in the window.
- (nullable NSData *)state;
- (BOOL)restoreState:(NSData *)state error:(NSError **)error;

/// The plugin's own view, nil when it has none. `resized` is told the new size when the plugin changes it.
- (nullable NSView *)openEditorWithResizeHandler:(void (^)(NSSize size))resized;
@property (readonly) BOOL editorCanResize;
/// The window was resized by hand: returns the size the plugin accepts.
- (NSSize)resizeEditorTo:(NSSize)size;
- (void)closeEditor;

/// Stops it and lets it go. Nothing works afterwards.
- (void)close;

@end

NS_ASSUME_NONNULL_END
