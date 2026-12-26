#import <AppKit/AppKit.h>
#import <AudioToolbox/AudioToolbox.h>

NS_ASSUME_NONNULL_BEGIN

/// The Cocoa view of a version 2 Audio Unit, or else a view with a control per parameter. Main thread.
NSView *_Nullable SDAudioUnitView(AudioUnit unit, NSSize preferredSize);

NS_ASSUME_NONNULL_END
