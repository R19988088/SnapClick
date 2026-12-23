#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CoreFoundation.h>

#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static void fail_timeout(int signal_number) {
    (void)signal_number;
    fputs("audio device start timed out\n", stderr);
    _exit(124);
}

static OSStatus render(
    AudioDeviceID device,
    const AudioTimeStamp *now,
    const AudioBufferList *input,
    const AudioTimeStamp *input_time,
    AudioBufferList *output,
    const AudioTimeStamp *output_time,
    void *context
) {
    (void)device;
    (void)now;
    (void)input;
    (void)input_time;
    (void)output;
    (void)output_time;
    (void)context;
    return noErr;
}

static void check(OSStatus status, const char *operation) {
    if (status == noErr) {
        return;
    }
    fprintf(stderr, "%s failed: %d (0x%08x)\n", operation, status, (unsigned int)status);
    exit(1);
}

int main(void) {
    signal(SIGALRM, fail_timeout);
    alarm(5);

    CFStringRef uid = CFSTR("com.snapclick.audio.control");
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyTranslateUIDToDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    check(AudioObjectGetPropertyData(
        kAudioObjectSystemObject,
        &address,
        sizeof(uid),
        &uid,
        &size,
        &device
    ), "resolve control output");
    if (device == kAudioObjectUnknown) {
        fputs("control output is not installed\n", stderr);
        return 1;
    }

    AudioDeviceIOProcID io_proc = NULL;
    check(AudioDeviceCreateIOProcID(device, render, NULL, &io_proc), "create I/O proc");
    check(AudioDeviceStart(device, io_proc), "start control output");
    usleep(250000);
    check(AudioDeviceStop(device, io_proc), "stop control output");
    check(AudioDeviceDestroyIOProcID(device, io_proc), "destroy I/O proc");

    alarm(0);
    puts("control output I/O start passed");
    return 0;
}
