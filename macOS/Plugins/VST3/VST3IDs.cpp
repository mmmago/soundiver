// The IDs that Sources/Effects/VST3/VST3InterfaceIDs.cpp, which the plug-ins have too, doesn't define.

#include "pluginterfaces/base/funknown.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include "pluginterfaces/vst/ivsteditcontroller.h"

using namespace Steinberg;

DEF_CLASS_IID (Vst::IMidiMapping)
DEF_CLASS_IID (Vst::IComponentHandler2)
DEF_CLASS_IID (Vst::IProcessContextRequirements)
