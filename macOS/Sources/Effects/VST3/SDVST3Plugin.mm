#import "SDVST3Plugin.h"

#include <map>
#include <string>

#include "VST3Host.h"

using namespace Steinberg;

static NSError *VST3Error(const std::string &message) {
    return [NSError errorWithDomain:@"Soundiver.VST3" code:1 userInfo:@{NSLocalizedDescriptionKey: @(message.c_str()) ?: @"The plugin failed."}];
}

/// The bundles stay loaded: many plugins don't expect to be unloaded.
static IPluginFactory *LoadFactory(NSString *path, NSError **error) {
    static std::map<std::string, IPluginFactory *> factories;
    std::string key = path.UTF8String;
    auto found = factories.find(key);
    if (found != factories.end()) return found->second;

    CFURLRef url = CFURLCreateWithFileSystemPath(kCFAllocatorDefault, (__bridge CFStringRef)path, kCFURLPOSIXPathStyle, true);
    CFBundleRef bundle = url ? CFBundleCreate(kCFAllocatorDefault, url) : nullptr;
    if (url) CFRelease(url);
    if (!bundle) {
        if (error) *error = VST3Error("This isn't a VST3 bundle.");
        return nullptr;
    }
    CFErrorRef loadError = nullptr;
    if (!CFBundleLoadExecutableAndReturnError(bundle, &loadError)) {
        NSString *reason = loadError ? ((__bridge NSError *)loadError).localizedDescription : @"Its code can't be loaded.";
        if (loadError) CFRelease(loadError);
        if (error) *error = VST3Error(reason.UTF8String);
        return nullptr;
    }
    typedef bool (*BundleEntry)(CFBundleRef);
    auto entry = (BundleEntry)CFBundleGetFunctionPointerForName(bundle, CFSTR("bundleEntry"));
    if (!entry) entry = (BundleEntry)CFBundleGetFunctionPointerForName(bundle, CFSTR("BundleEntry"));
    if (entry && !entry(bundle)) {
        if (error) *error = VST3Error("The plugin refused to start.");
        return nullptr;
    }
    typedef IPluginFactory *(*GetFactory)();
    auto getFactory = (GetFactory)CFBundleGetFunctionPointerForName(bundle, CFSTR("GetPluginFactory"));
    IPluginFactory *factory = getFactory ? getFactory() : nullptr;
    if (!factory) {
        if (error) *error = VST3Error("This bundle has no VST3 factory.");
        return nullptr;
    }
    VST3Host::introduce(factory);
    factories[key] = factory;
    return factory;
}
@implementation SDVST3Plugin {
    std::unique_ptr<VST3Host> _host;
    NSView *_container;
    void (^_touched)(uint32_t);
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)classesInBundleAtPath:(NSString *)path error:(NSError **)error {
    IPluginFactory *factory = LoadFactory(path, error);
    if (!factory) return nil;
    NSMutableArray *classes = [NSMutableArray array];
    for (auto &info : VST3Host::classes(factory)) {
        auto text = [](const std::string &string) { return @(string.c_str()) ?: @""; };
        [classes addObject:@{@"classID": text(info.classID), @"name": text(info.name), @"vendor": text(info.vendor), @"category": text(info.category),
                             @"subCategories": text(info.subCategories)}];
    }
    return classes;
}

+ (NSArray<NSNumber *> *)channelCountsOfClass:(NSString *)classID inBundleAtPath:(NSString *)path error:(NSError **)error {
    IPluginFactory *factory = LoadFactory(path, error);
    if (!factory) return nil;
    std::vector<int> found;
    std::string problem;
    if (!VST3Host::channelCounts(factory, classID.UTF8String, found, problem)) {
        if (error) *error = VST3Error(problem);
        return nil;
    }
    NSMutableArray<NSNumber *> *counts = [NSMutableArray array];
    for (int count : found) [counts addObject:@(count)];
    return counts;
}

- (instancetype)initWithBundleAtPath:(NSString *)path classID:(NSString *)classID error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _host = std::make_unique<VST3Host>();
    IPluginFactory *factory = LoadFactory(path, error);
    if (!factory) return nil;
    std::string problem;
    if (!_host->open(factory, classID.UTF8String, problem)) {
        if (error) *error = VST3Error(problem);
        return nil;
    }
    return self;
}

- (void)dealloc { [self close]; }

- (NSString *)name { return @(_host->name.c_str()) ?: @""; }
- (NSString *)classID { return @(_host->classID.c_str()); }

- (BOOL)prepareWithSampleRate:(double)sampleRate channels:(NSInteger)channels arrangement:(uint64_t)arrangement
                maximumFrames:(NSInteger)maximumFrames offline:(BOOL)offline error:(NSError **)error {
    std::string problem;
    if (_host->prepare(sampleRate, (int)channels, arrangement, (int)maximumFrames, offline, problem)) return YES;
    if (error) *error = VST3Error(problem);
    return NO;
}

- (void)process:(float **)channels count:(NSInteger)count frames:(NSInteger)frames { _host->process(channels, (int)count, (int)frames); }
- (void)reset { _host->reset(); }
- (NSInteger)latency { return _host->latency(); }
- (NSInteger)tail { return _host->tail(); }

- (void)enumerateParameters:(void (NS_NOESCAPE ^)(uint32_t, NSString *))block {
    _host->parameters([&](uint32_t parameter, const std::string &name) { block(parameter, @(name.c_str()) ?: @""); });
}

- (double)valueOfParameter:(uint32_t)parameter { return _host->value(parameter); }
- (void)setValue:(double)value ofParameter:(uint32_t)parameter { _host->setValue(parameter, value); }
- (void)showValue:(double)value ofParameter:(uint32_t)parameter { _host->showValue(parameter, value); }
- (void)moveParameter:(uint32_t)parameter to:(double)value { _host->moveParameter(parameter, value); }

- (void (^)(uint32_t))parameterTouched { return _touched; }
- (void)setParameterTouched:(void (^)(uint32_t))touched {
    _touched = [touched copy];
    void (^told)(uint32_t) = _touched;
    if (told) _host->setTouched([told](uint32_t parameter) { told(parameter); }); else _host->setTouched(nullptr);
}

- (NSData *)state {
    std::vector<char> data;
    return _host->state(data) ? [NSData dataWithBytes:data.data() length:data.size()] : nil;
}

- (BOOL)restoreState:(NSData *)state error:(NSError **)error {
    std::string problem;
    if (_host->restore((const char *)state.bytes, state.length, problem)) return YES;
    if (error) *error = VST3Error(problem);
    return NO;
}

- (NSView *)openEditorWithResizeHandler:(void (^)(NSSize))resized {
    if (_container) return _container;
    int width = 0, height = 0;
    if (!_host->makeView(kPlatformTypeNSView, width, height)) return nil;
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    __weak NSView *weakContainer = container;
    if (!_host->attachView((__bridge void *)container, kPlatformTypeNSView, [weakContainer, resized](int width, int height) {
        NSSize size = NSMakeSize(width, height);
        [weakContainer setFrameSize:size];
        resized(size);
    })) return nil;
    _container = container;
    return container;
}

- (BOOL)editorCanResize { return _host->viewCanResize(); }

- (NSSize)resizeEditorTo:(NSSize)size {
    if (!_container) return size;
    int width = (int)size.width, height = (int)size.height;
    _host->acceptedViewSize(width, height);
    [_container setFrameSize:NSMakeSize(width, height)];
    _host->setViewSize(width, height);
    return NSMakeSize(width, height);
}

- (void)closeEditor {
    _host->closeView();
    [_container removeFromSuperview];
    _container = nil;
}

- (void)close {
    [self closeEditor];
    _host->close();
}

@end
