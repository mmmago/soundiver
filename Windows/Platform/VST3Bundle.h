// Loads the code of a VST3 bundle: for the app and for its scanner.
#pragma once
#include <string>

namespace Steinberg { class IPluginFactory; }

/// The file with the code for this processor: in the bundle's folder, or the bundle itself when it's a single file. Empty when there's none.
std::wstring vst3Code(const std::wstring &bundle);
/// The bundles stay loaded: many plugins don't expect to be unloaded. nullptr when it can't be, `error` saying why.
Steinberg::IPluginFactory *vst3Factory(const std::wstring &bundle, std::string &error);
std::string utf8(const std::wstring &text);
