// Reads a VST3 bundle and writes what it found as JSON. The app runs it in a process of its own for each new bundle,
// so that a plugin that crashes or hangs while it's loaded doesn't take the app with it.
//   PluginScanner <bundle.vst3>                       {"classes": [...]}
//   PluginScanner --channels <classID> <bundle.vst3>  {"channels": [1, 2]}
//   PluginScanner --au-channels <type> <subtype> <manufacturer>  {"channels": [1, 2]}, the codes as decimal numbers
#import "SDVST3Plugin.h"
#import <AudioToolbox/AudioToolbox.h>
#include <initializer_list>
#include <unistd.h>

/// The numbers of channels an Audio Unit takes, in and out alike: what it accepts when it's initialized.
/// What they declare can't be relied upon: many take any number and say none.
static NSArray<NSNumber *> *AudioUnitChannelCounts(const char *type, const char *subtype, const char *manufacturer, NSError **error) {
    AudioComponentDescription description = {(OSType)strtoul(type, NULL, 10), (OSType)strtoul(subtype, NULL, 10), (OSType)strtoul(manufacturer, NULL, 10), 0, 0};
    AudioComponent component = AudioComponentFindNext(NULL, &description);
    AudioUnit unit = NULL;
    if (!component || AudioComponentInstanceNew(component, &unit) != noErr || !unit) {
        if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:kAudioUnitErr_InvalidElement userInfo:@{NSLocalizedDescriptionKey: @"The Audio Unit couldn't be created."}];
        return nil;
    }
    NSMutableArray<NSNumber *> *counts = [NSMutableArray array];
    for (UInt32 channels : {1u, 2u, 3u, 4u, 5u, 6u, 8u}) {
        AudioStreamBasicDescription format = {48000, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
                                              4, 1, 4, channels, 32, 0};
        UInt32 size = sizeof(format);
        if (AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, size) == noErr
            && AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, size) == noErr
            && AudioUnitInitialize(unit) == noErr) {
            [counts addObject:@(channels)];
            AudioUnitUninitialize(unit);
        }
    }
    AudioComponentInstanceDispose(unit);
    return counts;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSError *error = nil;
        NSDictionary *result = nil;
        if (argc == 2) {
            NSArray *classes = [SDVST3Plugin classesInBundleAtPath:@(argv[1]) error:&error];
            if (classes) result = @{@"classes": classes};
        } else if (argc == 4 && strcmp(argv[1], "--channels") == 0) {
            NSArray *channels = [SDVST3Plugin channelCountsOfClass:@(argv[2]) inBundleAtPath:@(argv[3]) error:&error];
            if (channels) result = @{@"channels": channels};
        } else if (argc == 5 && strcmp(argv[1], "--au-channels") == 0) {
            NSArray *channels = AudioUnitChannelCounts(argv[2], argv[3], argv[4], &error);
            if (channels) result = @{@"channels": channels};
        } else {
            fprintf(stderr, "usage: PluginScanner [--channels <classID>] <bundle.vst3> | --au-channels <type> <subtype> <manufacturer>\n");
            return 2;
        }
        if (!result) {
            fprintf(stderr, "%s\n", error.localizedDescription.UTF8String);
            _exit(1);
        }
        NSData *json = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
        fwrite(json.bytes, 1, json.length, stdout);
        fflush(stdout);
        // Without the plugin's own cleanup, which some only expect from a host that unloads them.
        _exit(0);
    }
}
