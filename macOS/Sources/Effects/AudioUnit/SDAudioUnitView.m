#import "SDAudioUnitView.h"
#import <AudioToolbox/AUCocoaUIView.h>
#import <CoreAudioKit/CoreAudioKit.h>

static NSView *CocoaView(AudioUnit unit, NSSize preferredSize) {
    UInt32 size = 0;
    Boolean writable = false;
    if (AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, &size, &writable) != noErr || size < sizeof(AudioUnitCocoaViewInfo)) return nil;
    AudioUnitCocoaViewInfo *info = malloc(size);
    if (AudioUnitGetProperty(unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, info, &size) != noErr) {
        free(info);
        return nil;
    }
    NSURL *location = (__bridge_transfer NSURL *)info->mCocoaAUViewBundleLocation;
    NSUInteger classCount = (size - sizeof(CFURLRef)) / sizeof(CFStringRef);
    NSString *className = classCount > 0 ? (__bridge_transfer NSString *)info->mCocoaAUViewClass[0] : nil;
    for (NSUInteger i = 1; i < classCount; i++) CFRelease(info->mCocoaAUViewClass[i]);
    free(info);
    if (!location || !className) return nil;
    Class factoryClass = [[NSBundle bundleWithURL:location] classNamed:className];
    if (![factoryClass conformsToProtocol:@protocol(AUCocoaUIBase)]) return nil;
    id<AUCocoaUIBase> factory = [[factoryClass alloc] init];
    return [factory uiViewForAudioUnit:unit withSize:preferredSize];
}

NSView *SDAudioUnitView(AudioUnit unit, NSSize preferredSize) {
    NSView *view = CocoaView(unit, preferredSize);
    if (view) return view;
    AUGenericView *generic = [[AUGenericView alloc] initWithAudioUnit:unit displayFlags:AUViewParametersDisplayFlag | AUViewPropertiesDisplayFlag];
    generic.showsExpertParameters = YES;
    return generic;
}
