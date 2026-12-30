// What the port in Cubase (port.cpp), what installs it (setup.cpp) and Soundiver (Platform/Pipe.cpp) all have to know.
#pragma once
/// As Cubase shows it, and as Soundiver's script looks for it.
#define portName L"Soundiver Spot"
/// One line of JSON at most.
#define portMessageSize 65536
/// Where Windows is told of it, and where its file is, in Windows' own folder: Windows doesn't take a path with a space there, so not in
/// "Program Files". A new version has another number: Windows doesn't replace a DLL that is loaded, and every app that uses MIDI may have it.
#define portKey L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Drivers32"
#define portFolder L"\\Soundiver"
#define portFile L"SoundiverSpot1.dll"
/// The entries that Windows reads there: "midi", then "midi1" to "midi9".
#define portEntries 10
