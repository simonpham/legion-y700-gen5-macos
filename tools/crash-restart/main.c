/* crash-restart look|restart: the tablet that waits black in the crash-dump mode, over the cable. Even "look" takes the greeting, which comes only once.
 * cc -Wall -Wextra -I$(brew --prefix)/include/libusb-1.0 -L$(brew --prefix)/lib -o crash-restart main.c -lusb-1.0 */
#include <libusb.h>
#include "sahara.h"

struct usb { libusb_device_handle *handle; uint8_t in, out; };
static int move(struct usb *u, uint8_t end, void *data, int bytes)
{
    int moved = 0;
    const int error = libusb_bulk_transfer(u->handle, end, data, bytes, &moved, 5000);
    return error ? -100 + error : moved;
}
static int usb_read(void *self, void *data, int most) { struct usb *u = self; return move(u, u->in, data, most); }
static int usb_write(void *self, const void *data, int bytes) { struct usb *u = self; return move(u, u->out, (void *)(uintptr_t)data, bytes); }

int main(int count, char **words)
{
    if (count != 2 || (strcmp(words[1], "look") && strcmp(words[1], "restart"))) { fprintf(stderr, "crash-restart look|restart\n"); return 2; }
    libusb_context *context = NULL;
    struct usb u = {0};
    if (libusb_init(&context)) return 1;
    u.handle = libusb_open_device_with_vid_pid(context, 0x05c6, 0x900e);
    if (!u.handle) { puts("no tablet in the crash-dump mode"); return 1; }
    struct libusb_config_descriptor *config = NULL;
    int code = 1;
    if (!libusb_get_active_config_descriptor(libusb_get_device(u.handle), &config) && config->bNumInterfaces == 1) {
        const struct libusb_interface_descriptor *d = config->interface[0].altsetting;
        for (int n = 0; n < d->bNumEndpoints; ++n)
            if ((d->endpoint[n].bmAttributes & 3) == LIBUSB_TRANSFER_TYPE_BULK) *(d->endpoint[n].bEndpointAddress & 0x80 ? &u.in : &u.out) = d->endpoint[n].bEndpointAddress;
        const int claimed = u.in && u.out ? libusb_claim_interface(u.handle, d->bInterfaceNumber) : -1;
        if (claimed) printf("the port could not be taken (%d)\n", claimed);
        else {
            char text[160];
            const struct s_io io = {usb_read, usb_write, &u};
            const int result = s_restart(&io, !strcmp(words[1], "restart"), text, sizeof text);
            puts(text);
            code = result < 0;
            libusb_release_interface(u.handle, d->bInterfaceNumber);
        }
        libusb_free_config_descriptor(config);
    } else puts("the port does not look like the crash-dump mode's");
    libusb_close(u.handle);
    libusb_exit(context);
    return code;
}
