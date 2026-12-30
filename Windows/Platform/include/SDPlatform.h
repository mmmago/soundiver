// What Soundiver needs of Windows, as plain C for Swift: drawing (Direct2D), text (DirectWrite), windows and events, sound (WASAPI) and sound files.
// Points are 1/96 inch, y goes down, colors aren't premultiplied. Everything here is for the main thread, unless it says otherwise.
#pragma once
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct { double x, y; } SDPoint;
typedef struct { double x, y, width, height; } SDRect;
typedef struct { float r, g, b, a; } SDColor;
typedef struct { double a, b, c, d, tx, ty; } SDTransform;
typedef struct { float place; SDColor color; } SDStop;

// ---- Drawing

/// Where things are drawn: a picture being recorded, a window or a bitmap in memory.
typedef struct SDContext SDContext;
/// What a view has drawn, kept to be drawn again.
typedef struct SDPicture SDPicture;
/// Pixels, kept in memory and sent to the graphics card when first drawn.
typedef struct SDImage SDImage;

/// 0 move, 1 line, 2 curve (two controls, then the end), 3 close.
typedef struct { int32_t verb; SDPoint points[3]; } SDPathElement;

/// BGRA premultiplied, the first row at the top. `pixels` must live as long as the context; it's written by `sd_context_flush`. Any thread, one at a time.
SDContext *sd_bitmap_context_create(void *pixels, int32_t width, int32_t height, int32_t stride);
void sd_context_flush(SDContext *context);
void sd_context_release(SDContext *context);

SDContext *sd_picture_begin(void);
SDPicture *sd_picture_end(SDContext *context);
void sd_picture_release(SDPicture *picture);

void sd_context_save(SDContext *context);
void sd_context_restore(SDContext *context);
SDTransform sd_context_transform(SDContext *context);
void sd_context_set_transform(SDContext *context, SDTransform transform);
void sd_context_clip_rect(SDContext *context, SDRect rect);
void sd_context_clip_path(SDContext *context, const SDPathElement *path, int32_t count, bool evenOdd);
/// What is drawn until the end of the layer is faded as a whole. `blend`: see `sd_context_set_blend`. Balanced with save and restore.
void sd_context_begin_layer(SDContext *context, float alpha, int32_t blend);
void sd_context_end_layer(SDContext *context);
/// 0 over, 1 added, 2 copy, 3 erase (what is there goes where it's drawn).
void sd_context_set_blend(SDContext *context, int32_t blend);
/// Under each thing drawn, until the state is restored. The offset is on screen, y down. An alpha of 0: none.
void sd_context_set_shadow(SDContext *context, double dx, double dy, double blur, SDColor color);
/// What can be seen of where it draws, in its own space: the clip.
SDRect sd_visible_rect(SDContext *context);
void sd_context_clear(SDContext *context, SDRect rect);
void sd_context_set_antialias(SDContext *context, bool on);

void sd_fill_rect(SDContext *context, SDRect rect, SDColor color);
void sd_fill_rects(SDContext *context, const SDRect *rects, int32_t count, SDColor color);
void sd_fill_path(SDContext *context, const SDPathElement *path, int32_t count, bool evenOdd, SDColor color);
void sd_stroke_path(SDContext *context, const SDPathElement *path, int32_t count, double width, int32_t cap, int32_t join, const double *dashes, int32_t dashCount, double phase, SDColor color);
/// Over the clip, or in the path when there is one.
void sd_fill_linear(SDContext *context, const SDPathElement *path, int32_t count, SDPoint from, SDPoint to, const SDStop *stops, int32_t stopCount);
void sd_fill_radial(SDContext *context, const SDPathElement *path, int32_t count, SDPoint center, double radius, const SDStop *stops, int32_t stopCount);
/// `interpolation`: 0 nearest, 1 linear, 2 high quality.
void sd_draw_image(SDContext *context, SDImage *image, SDRect source, SDRect target, float alpha, int32_t interpolation);
void sd_draw_picture(SDContext *context, SDPicture *picture);

/// BGRA premultiplied; copied. Any thread.
SDImage *sd_image_create(const void *pixels, int32_t width, int32_t height, int32_t stride);
/// The same with red first.
SDImage *sd_image_create_rgba(const void *pixels, int32_t width, int32_t height, int32_t stride);
/// PNG, JPEG, ICO… NULL when it can't be read.
SDImage *sd_image_decode(const void *bytes, int64_t length);
void sd_image_size(SDImage *image, int32_t *width, int32_t *height);
const void *sd_image_pixels(SDImage *image, int32_t *stride);
void sd_image_retain(SDImage *image);
void sd_image_release(SDImage *image);
bool sd_image_write_png(SDImage *image, const uint16_t *path);

// ---- Text

/// `weight` from 100 to 900. `width` in percent of the normal one.
typedef struct { double size; int32_t weight; bool italic, monospaced, tabularDigits; int32_t width; } SDFont;
typedef struct { double width, height, baseline, lastBaseline; int32_t lines; } SDTextSize;
typedef struct SDTextLayout SDTextLayout;

/// The fonts of the app: every file of this folder. Before any text.
void sd_fonts_load(const uint16_t *folder);
typedef struct { double ascent, descent, lineHeight, capHeight, xHeight; } SDFontMetrics;
SDFontMetrics sd_font_metrics(SDFont font);
/// `lines` 0: as many as it takes. `truncation`: 0 none, 1 at the end, 2 in the middle, 3 at the start. `alignment`: 0 left, 1 center, 2 right.
SDTextLayout *sd_text_create(const uint16_t *text, int32_t length, SDFont font, double maxWidth, int32_t lines, int32_t truncation, int32_t alignment);
void sd_text_set_font(SDTextLayout *layout, int32_t start, int32_t length, SDFont font);
void sd_text_set_color(SDTextLayout *layout, int32_t start, int32_t length, SDColor color);
void sd_text_set_underline(SDTextLayout *layout, int32_t start, int32_t length);
void sd_text_set_kern(SDTextLayout *layout, int32_t start, int32_t length, double points);
SDTextSize sd_text_size(SDTextLayout *layout);
/// The place of the caret before the character `index`.
SDRect sd_text_caret(SDTextLayout *layout, int32_t index);
int32_t sd_text_index(SDTextLayout *layout, double x, double y);
void sd_text_draw(SDContext *context, SDTextLayout *layout, double x, double y, SDColor color);
void sd_text_release(SDTextLayout *layout);

// ---- Windows

typedef struct SDWindow SDWindow;

typedef enum {
    SDEventMouseMove = 1, SDEventMouseDown, SDEventMouseUp, SDEventMouseExit, SDEventScroll, SDEventMagnify,
    SDEventKeyDown, SDEventKeyUp, SDEventText, SDEventModifiers,
    SDEventResize, SDEventRender, SDEventClose, SDEventFocus, SDEventBlur, SDEventScale, SDEventMoved, SDEventCaptureLost,
    SDEventDragOver, SDEventDragLeave, SDEventDrop, SDEventForeignKeyDown, SDEventForeignKeyUp, SDEventAppActivate, SDEventAppDeactivate, SDEventAppearance, SDEventDrives,
} SDEventKind;

enum { SDShift = 1, SDControl = 2, SDAlt = 4, SDWindowsKey = 8, SDCapsLock = 16 };

typedef struct {
    int32_t kind;
    /// In the window, for the mouse and what is dragged over it.
    double x, y;
    /// 0 left, 1 right, 2 middle.
    int32_t button, clicks;
    /// Scrolled, in points. `precise`: by a touchpad.
    double dx, dy;
    bool precise, repeats, extended;
    int32_t modifiers;
    /// The virtual key, and the place of the key on the keyboard (scan code).
    int32_t key, scan;
    /// Text typed (with the key that typed it, or by itself from an input method), or the files dragged, one per line.
    const uint16_t *text;
    double time;
} SDEvent;

/// Returns whether it was used. For `SDEventDragOver`: whether it can be dropped there. `SDEventForeignKeyDown` and `Up`: a key pressed in a plugin's own
/// window inside this one, which gets it when it isn't used.
typedef bool (*SDEventHandler)(void *user, const SDEvent *event);
/// What is at this place of a window without a title bar: 0 the content, 1 what moves the window, 2 minimize, 3 maximize, 4 close.
typedef int32_t (*SDHitHandler)(void *user, double x, double y);

/// `style`: 0 a window with its frame drawn by the app, 1 a popup that takes no focus (menus, tooltips), 2 a popup that can (popovers), 3 a dialog over its owner.
SDWindow *sd_window_create(const uint16_t *title, SDRect frame, int32_t style, SDWindow *owner, void *user, SDEventHandler handler, SDHitHandler hit);
/// For a plug-in: inside a window of the DAW (an `HWND`), as large as it. `scale`: pixels per point.
SDWindow *sd_window_create_inside(void *parent, double scale, void *user, SDEventHandler handler, SDHitHandler hit);
void sd_window_set_size_inside(SDWindow *window, double width, double height, double scale);
void sd_window_destroy(SDWindow *window);
/// For the app to be open only once: gives the files (one per line, maybe none) to the one that is already open under this name, which comes to the front, and
/// returns true. Otherwise this one is it: `opened` gets, on the main thread, those that the next ones give.
bool sd_app_hand_over(const uint16_t *name, const uint16_t *files, void (*opened)(const uint16_t *files));
void sd_window_show(SDWindow *window, bool activate);
void sd_window_hide(SDWindow *window);
bool sd_window_is_visible(SDWindow *window);
bool sd_window_is_minimized(SDWindow *window);
bool sd_window_is_maximized(SDWindow *window);
void sd_window_minimize(SDWindow *window);
void sd_window_toggle_maximized(SDWindow *window);
void sd_window_activate(SDWindow *window);
void sd_window_set_enabled(SDWindow *window, bool enabled);
/// On the screens, in points of the window's scale.
SDRect sd_window_frame(SDWindow *window);
void sd_window_set_frame(SDWindow *window, SDRect frame);
void sd_window_set_minimum(SDWindow *window, double width, double height, double maxWidth, double maxHeight);
void sd_window_set_title(SDWindow *window, const uint16_t *title);
void sd_window_set_dark(SDWindow *window, bool dark);
double sd_window_scale(SDWindow *window);
void *sd_window_handle(SDWindow *window);
/// Above the other windows of the app, but not above those of the other apps. No button in the taskbar.
void sd_window_float(SDWindow *window);
/// Its content is to be drawn again: `SDEventRender` comes with the next frame.
void sd_window_invalidate(SDWindow *window);
/// What has changed is in `areas`, or anywhere when `count` is negative. The content is then to be drawn once for each of the `passes`, after `sd_window_pass`: usually one, or a few small ones far from each other. NULL when there's nothing to draw.
SDContext *sd_window_begin(SDWindow *window, const SDRect *areas, int32_t count, int32_t *passes);
/// Only what is in the part it returns, in pixels, is drawn from now on.
SDRect sd_window_pass(SDWindow *window, SDContext *context, int32_t pass, SDColor background);
void sd_window_end(SDWindow *window);
/// The same as a window's, but for an image: what the tests look at. Its pictures are those of the windows.
SDContext *sd_offscreen_begin(int32_t width, int32_t height, double scale, SDColor background);
SDImage *sd_offscreen_end(SDContext *context);
/// Moves the window with the mouse, whose button is pressed, until it's released.
void sd_window_drag(SDWindow *window);
void sd_window_capture(SDWindow *window, bool on);
void sd_window_caret(SDWindow *window, SDRect caret);
/// The room for windows on the screen that has the most of this one, or the main one.
SDRect sd_screen_frame(SDWindow *window);

/// 0 arrow, 1 text, 2 hand, 3 ↔, 4 ↕, 5 cross, 6 open hand, 7 closed hand, 8 not allowed.
void sd_cursor_set(int32_t cursor);
/// One made from a picture, with its hot spot in pixels.
void *sd_cursor_create(SDImage *image, int32_t x, int32_t y);
void sd_cursor_show(void *cursor);
/// How many pixels a point has on the main screen.
double sd_system_scale(void);
SDPoint sd_mouse_location(void);
int32_t sd_mouse_buttons(void);
int32_t sd_modifiers(void);

/// Handles what has come: the events of the windows, then what the main queue was given. Waits at most `seconds` for something. False once the app was asked to quit.
bool sd_run_once(double seconds);
/// The main queue of dispatch: what says that something is in it, and what does it.
void sd_set_queue(void *handle, void (*drain)(void));

/// Whether this is a plug-in, in the process of a DAW.
bool sd_is_hosted(void);
/// The program, or the plug-in.
uint16_t *sd_module_path(void);
/// There, `turn` is called by the loop of the DAW, about 60 times a second, from the first start to the last stop.
void sd_host_start(void (*turn)(void));
void sd_host_stop(void);
/// Sends `SDEventRender` to the windows that are to be drawn again. Waits for the screen.
void sd_render(void);
/// Seconds until it draws again: once for each picture of the screen.
double sd_render_wait(void);
bool sd_needs_render(void);
/// Called about each frame while Windows has a loop of its own (a window being moved or resized), in place of `sd_render`.
void sd_set_modal_handler(void (*handler)(void));
void sd_quit(void);
void sd_initialize(void);
double sd_time(void);
double sd_double_click_time(void);
bool sd_system_is_dark(void);

// ---- Sound files (any thread, one at a time for each)

typedef struct SDSoundFile SDSoundFile;
typedef struct {
    double rate;
    int64_t frames;
    int32_t channels;
    /// Of each sample, 0 when compressed.
    int32_t bits;
    bool isFloat;
    /// As Core Audio's: 'lpcm', 'flac', '.mp3', 'aac ', 'alac', 'ulaw', 'alaw'…
    uint32_t codec;
    /// What the channels are, as Core Audio's AudioChannelLayout. A tag of 0 with labels, 0x10000 with a bitmap; all 0: the file doesn't say.
    uint32_t layoutTag, layoutBitmap;
    int32_t labelCount;
    uint32_t labels[64];
} SDSoundInfo;

/// NULL when it can't be read.
SDSoundFile *sd_sound_open(const uint16_t *path);
void sd_sound_close(SDSoundFile *file);
SDSoundInfo sd_sound_info(SDSoundFile *file);
/// From `frame`, one buffer for each channel. Returns how many frames there were, or -1 for an error.
int64_t sd_sound_read(SDSoundFile *file, int64_t frame, float *const *channels, int64_t count);
/// What Windows reads of the tags of a file, "name\tvalue" on each line (title, comments, album, artist, genre, year, tracknumber, composer, copyright, encoder, tempo, key). To free.
uint16_t *sd_sound_tags(const uint16_t *path);
/// The picture in it, to free. NULL without one.
void *sd_sound_artwork(const uint16_t *path, int64_t *length);

// ---- Rate, speed and pitch (any thread, one at a time for each)

typedef struct SDResampler SDResampler;
/// `width`: how many of the source's frames on each side make one, 64 for what is kept, 16 for what is only heard.
SDResampler *sd_resampler_create(int32_t channels, int32_t width);
void sd_resampler_release(SDResampler *resampler);
void sd_resampler_reset(SDResampler *resampler);
/// How many frames of the source to give before `frames` can be taken at `ratio` (source frames for each one).
int32_t sd_resampler_needs(SDResampler *resampler, double ratio, int32_t frames);
void sd_resampler_push(SDResampler *resampler, const float *const *channels, int32_t frames);
/// Nothing comes after what was pushed: silence is taken instead. `sd_resampler_take` then stops at the end of the source.
void sd_resampler_end(SDResampler *resampler);
int32_t sd_resampler_take(SDResampler *resampler, double ratio, float *const *channels, int32_t frames);

/// Changes the pitch without the speed, and the speed without the pitch.
typedef struct SDStretch SDStretch;
SDStretch *sd_stretch_create(int32_t channels, double rate);
void sd_stretch_release(SDStretch *stretch);
void sd_stretch_reset(SDStretch *stretch);
void sd_stretch_set_semitones(SDStretch *stretch, double semitones);
/// How many frames of the source to give to `sd_stretch_start`, so that what comes out begins with the sound.
int32_t sd_stretch_lead(SDStretch *stretch, double speed);
void sd_stretch_start(SDStretch *stretch, const float *const *input, int32_t frames);
void sd_stretch_process(SDStretch *stretch, const float *const *input, int32_t inputFrames, float *const *output, int32_t outputFrames);

// ---- Sound output

typedef struct {
    /// Stays the same while the app runs.
    uint32_t id;
    uint16_t uid[200], name[128];
    int32_t channels;
    /// Windows' speakers (SPEAKER_FRONT_LEFT…), 0 when it doesn't say.
    uint32_t mask;
    double rate;
} SDDevice;
/// Every connected output. Any thread, as those that follow.
int32_t sd_devices(SDDevice *devices, int32_t capacity);
bool sd_device(uint32_t id, SDDevice *device);
/// 0 without any.
uint32_t sd_device_default(void);
uint32_t sd_device_with_uid(const uint16_t *uid);
/// Called on any thread when an output comes, goes, changes or becomes the default one. Added to those already watching.
void sd_devices_watch(void *user, void (*changed)(void *user));

typedef struct SDOutput SDOutput;
/// On the thread of the sound: fills `frames` of each channel.
typedef void (*SDRender)(void *user, float *const *channels, int32_t channelCount, int32_t frames);
/// NULL when it's refused. `lost`, on any thread: the device is gone, or its format changed.
SDOutput *sd_output_start(uint32_t device, void *user, SDRender render, void (*lost)(void *user));
/// Once it has returned, `render` isn't called any more. On the thread of the sound (from `render` or `lost`), it ends once they have returned.
void sd_output_stop(SDOutput *output);
/// Seconds between what is rendered and what is heard.
double sd_output_latency(SDOutput *output);

// ---- Files, memory and connections

/// Every file under `root`, those of the folders after them: the path from it, with "/". `folder` says whether to go in one. False when the root can't be read;
/// `complete` is false when a folder in it couldn't.
typedef bool (*SDFolderVisit)(void *user, const uint16_t *path, const uint16_t *name);
typedef void (*SDFileVisit)(void *user, const uint16_t *path, const uint16_t *name, int64_t size, double modified);
bool sd_walk(const uint16_t *root, void *user, SDFolderVisit folder, SDFileVisit file, bool *complete);

/// A temporary file that goes with the app, however it ends. NULL when it's refused.
void *sd_nameless_file(void);
void sd_nameless_file_close(void *file);
bool sd_nameless_file_write(void *file, const void *bytes, int64_t size, int64_t offset);
bool sd_nameless_file_read(void *file, void *bytes, int64_t size, int64_t offset);

/// Memory shared by the processes of the user, by name, all zeros at first. NULL when it's refused.
void *sd_shared_memory(const uint16_t *name, int64_t bytes, void **memory);
void sd_shared_memory_close(void *mapping, void *memory);

/// The SHA-256 of what is added. `digest`: 32 bytes, or nothing when it isn't wanted any more.
void *sd_sha256_start(void);
void sd_sha256_add(void *hash, const void *bytes, int64_t count);
void sd_sha256_end(void *hash, uint8_t *digest);
/// The clock of `sd_time`, the same in every process.
uint64_t sd_ticks(void);
double sd_ticks_per_second(void);

/// A connection to a port of this computer. NULL when nothing listens there.
typedef struct SDSocket SDSocket;
SDSocket *sd_socket_open(int32_t port);
void sd_socket_close(SDSocket *socket);
bool sd_socket_write(SDSocket *socket, const void *bytes, int32_t count);
/// How many bytes came, 0 once it's closed or lost, -1 when nothing came for `milliseconds`.
int32_t sd_socket_read(SDSocket *socket, void *bytes, int32_t capacity, int32_t milliseconds);

/// Ends a process at once.
void sd_kill(int32_t process);
/// A variable of the user's environment, for the apps opened from now on. NULL takes it out.
bool sd_environment_set(const uint16_t *name, const uint16_t *value);

/// A named pipe of this session that another program connects to, one at a time, again and again: messages both ways, of 64 KB at most. `received`, on a
/// thread of its own. While somebody else has that name, it waits for it.
typedef struct SDPipe SDPipe;
SDPipe *sd_pipe_open(const uint16_t *name, void *user, void (*received)(void *user, const uint8_t *bytes, int32_t count));
/// false when nobody is there.
bool sd_pipe_send(SDPipe *pipe, const uint8_t *bytes, int32_t count);
/// Nothing is received any more once it's done.
void sd_pipe_close(SDPipe *pipe);

// ---- MIDI

/// Whether Windows knows the port for Cubase (CubasePort), in the version that this app has.
bool sd_cubase_port_is_there(void);
/// The names of the connected inputs, one per line, to free.
uint16_t *sd_midi_inputs(void);
typedef struct SDMIDIInput SDMIDIInput;
/// `received`, on a thread of the system: the bytes of a channel message, the first one in the low bits.
SDMIDIInput *sd_midi_open(int32_t index, void *user, void (*received)(void *user, uint32_t message));
void sd_midi_close(SDMIDIInput *input);

// ---- System

bool sd_clipboard_set(const uint16_t *text);
/// To free with `sd_free`. NULL without text.
uint16_t *sd_clipboard_text(void);
/// What the clipboard has, whatever it is, to be put back or let go of. NULL when it can't be read.
typedef struct SDClipboard SDClipboard;
SDClipboard *sd_clipboard_keep(void);
void sd_clipboard_release(SDClipboard *kept);
/// They return the number of the clipboard's contents from then on, 0 when another app keeps it. Neither goes in its history.
uint32_t sd_clipboard_put_file(const uint16_t *path);
uint32_t sd_clipboard_put_back(SDClipboard *kept);
/// Another number: something else was copied.
uint32_t sd_clipboard_number(void);
void sd_free(void *pointer);
/// Drags files out of the app, as a copy. Returns whether they were dropped somewhere.
bool sd_drag_files(const uint16_t *const *paths, int32_t count, SDImage *image, double x, double y);
/// 0 files, 1 a folder, 2 where to save. One path per line, to free; NULL when cancelled. `types`: "wav;aif", or NULL.
uint16_t *sd_choose_file(SDWindow *owner, int32_t kind, bool several, const uint16_t *title, const uint16_t *button, const uint16_t *name, const uint16_t *folder, const uint16_t *types);
/// Windows' color dialog. False when cancelled.
bool sd_choose_color(SDWindow *owner, SDColor *color);
void sd_reveal(const uint16_t *const *paths, int32_t count);
void sd_open(const uint16_t *target);
/// Starts a program with its arguments, without waiting for it.
bool sd_start(const uint16_t *program, const uint16_t *arguments);
/// Windows asks the user first. Waits for its answer: never on the main thread. -1 when the user refused, 1 when it can't be started.
int32_t sd_run_as_administrator(const uint16_t *program, const uint16_t *arguments);
/// A program or a DLL that is open: Windows won't replace it. false when there's no such file.
bool sd_is_in_use(const uint16_t *path);
bool sd_recycle(const uint16_t *path);
void sd_beep(void);
/// What the key types with the layout of the keyboard, without any modifier: 0 when nothing.
uint16_t sd_key_character(int32_t key, int32_t scan, bool shift);
int32_t sd_key_for_scan(int32_t scan);
/// The names (exe) of the apps that run, one per line, to free.
uint16_t *sd_running_apps(void);
/// The file of one that runs, by its name, to free.
uint16_t *sd_running_app_path(const uint16_t *name);
/// Where an app is, from its file's name ("App Paths", which installers write). Nothing when it isn't there.
uint16_t *sd_app_path(const uint16_t *name);
bool sd_activate_app(const uint16_t *name);

/// A text of the user's part of the registry. Returns whether it changed.
bool sd_registry_set(const uint16_t *key, const uint16_t *name, const uint16_t *value);

// ---- Speech. All of it at 16 kHz, but what `sd_voice_feed` takes. None of it is for two threads at once, but `sd_recognizer_read`.

typedef struct SDRecognizer SDRecognizer;
typedef struct SDVoiceDetector SDVoiceDetector;

/// Whether its libraries are beside the app.
bool sd_speech_is_there(void);
/// `folder`: where Parakeet is. It takes about a second, and as much memory as the files. NULL when it can't be read.
SDRecognizer *sd_recognizer_create(const uint16_t *folder, int32_t threads);
void sd_recognizer_release(SDRecognizer *recognizer);
/// What is said in a passage of at most half a minute that starts at `start`, in seconds: a line for each piece of a word, when it starts and ends in
/// milliseconds, then its text, which has a space first when it begins a word. To be freed with `sd_free`.
char *sd_recognizer_read(SDRecognizer *recognizer, const float *samples, int32_t count, double start);

/// `threshold`: from 0 to 1, how sure it has to be. `silence`, in seconds: what ends a passage. `longest`: past it, one is cut at its first pause.
SDVoiceDetector *sd_voice_create(const uint16_t *model, double sampleRate, float threshold, float silence, float longest);
void sd_voice_release(SDVoiceDetector *detector);
void sd_voice_feed(SDVoiceDetector *detector, const float *samples, int32_t count);
/// Nothing comes after: the last passage ends there.
void sd_voice_finish(SDVoiceDetector *detector);
/// The next passage with a voice, which stays there until the next call: when it starts, and its samples. NULL when there is none for now.
const float *sd_voice_next(SDVoiceDetector *detector, double *start, int32_t *count);

// ---- Downloads

/// Takes a file of `length` bytes over HTTPS, going on from what is already at `path`. `progress`, told how many bytes are there, stops it with false; what
/// is there stays. A `length` of -1: all that comes, of a small one, at a new `path`. NULL once it's whole, or else what went wrong, to be freed with `sd_free`. It waits for all of it: never on the main thread.
char *sd_download(const uint16_t *url, const uint16_t *path, int64_t length, void *user, bool (*progress)(void *user, int64_t bytes));
/// `text`: 65 characters. false when the file can't be read.
bool sd_sha256(const uint16_t *path, char *text);

// ---- VST3 effects

typedef struct SDPluginHost SDPluginHost;

/// Whether there is code in this bundle (a folder, or a single file) for the processor that this app is made for.
bool sd_vst3_is_loadable(const uint16_t *path);
/// The bundle stays loaded. `classID`: nil takes its first effect. NULL when it can't be opened, `error` saying why (to be freed with `sd_free`).
SDPluginHost *sd_vst3_open(const uint16_t *path, const char *classID, char **error);
void sd_vst3_close(SDPluginHost *host);
void sd_vst3_release(SDPluginHost *host);
const char *sd_vst3_name(SDPluginHost *host);
const char *sd_vst3_class(SDPluginHost *host);
bool sd_vst3_prepare(SDPluginHost *host, double sampleRate, int32_t channels, uint64_t arrangement, int32_t maximumFrames, bool offline, char **error);
void sd_vst3_process(SDPluginHost *host, float **channels, int32_t count, int32_t frames);
void sd_vst3_reset(SDPluginHost *host);
int64_t sd_vst3_latency(SDPluginHost *host);
/// INT64_MAX when it can sound for ever.
int64_t sd_vst3_tail(SDPluginHost *host);
void sd_vst3_parameters(SDPluginHost *host, void *user, void (*each)(void *user, uint32_t parameter, const char *name));
double sd_vst3_value(SDPluginHost *host, uint32_t parameter);
void sd_vst3_set_value(SDPluginHost *host, uint32_t parameter, double value);
void sd_vst3_show_value(SDPluginHost *host, uint32_t parameter, double value);
void sd_vst3_move(SDPluginHost *host, uint32_t parameter, double value);
/// Told each parameter changed in the plugin's window. NULL: no longer.
void sd_vst3_watch(SDPluginHost *host, void *user, void (*touched)(void *user, uint32_t parameter));
/// To be freed with `sd_free`. NULL when it has none.
void *sd_vst3_state(SDPluginHost *host, int64_t *length);
bool sd_vst3_restore(SDPluginHost *host, const void *bytes, int64_t length, char **error);
/// Sizes in pixels. false when it has no window.
bool sd_vst3_make_view(SDPluginHost *host, double scale, int32_t *width, int32_t *height);
bool sd_vst3_attach_view(SDPluginHost *host, void *parent, void *user, void (*resized)(void *user, int32_t width, int32_t height));
bool sd_vst3_view_can_resize(SDPluginHost *host);
void sd_vst3_accepted_size(SDPluginHost *host, int32_t *width, int32_t *height);
void sd_vst3_set_view_size(SDPluginHost *host, int32_t width, int32_t height);
void sd_vst3_set_view_scale(SDPluginHost *host, double scale);
void sd_vst3_close_view(SDPluginHost *host);

/// A window of Windows' own inside one of the app's, for what draws by itself: a plugin's. In pixels, from the top left corner of its content.
void *sd_child_create(SDWindow *window, int32_t x, int32_t y, int32_t width, int32_t height);
void sd_child_place(void *child, int32_t x, int32_t y, int32_t width, int32_t height);
void sd_child_show(void *child, bool isShown);
void sd_child_destroy(void *child);

#ifdef __cplusplus
}
#endif
