/*
 * bashclub-fbfill: Startbild auf den ganzen Bildschirm bringen (ruhiger Start)
 *
 *   bashclub-fbfill <framebuffer> <rrggbb> <breite>x<höhe>
 *
 * Der Stub (systemd-stub) zeichnet das Startbild mittig und füllt den Rest
 * des Bildschirms fest schwarz. Dieses Werkzeug füllt im ZFSBootMenu alles
 * außerhalb des mittigen Rechtecks <breite>x<höhe> (dort steht das
 * Startbild, gleiche Lage wie beim Stub) mit der Hintergrundfarbe der Marke.
 * Das Bild selbst bleibt unberührt, es springt also nichts.
 *
 * Rückgabe: 0 gefüllt, 1 Aufruf falsch, 2 kein passender Framebuffer.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <fcntl.h>
#include <linux/fb.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

static uint32_t channel(unsigned value, const struct fb_bitfield *f)
{
	if (f->length == 0)
		return 0;
	return (uint32_t)(value >> (8 - (f->length > 8 ? 8 : f->length))) << f->offset;
}

int main(int argc, char **argv)
{
	struct fb_var_screeninfo var;
	struct fb_fix_screeninfo fix;
	unsigned long rgb;
	unsigned w, h;
	char *end;

	if (argc != 4 || strlen(argv[2]) != 6 || sscanf(argv[3], "%ux%u", &w, &h) != 2) {
		fprintf(stderr, "Aufruf: %s <framebuffer> <rrggbb> <breite>x<höhe>\n", argv[0]);
		return 1;
	}
	rgb = strtoul(argv[2], &end, 16);
	if (*end) {
		fprintf(stderr, "%s: Farbe %s ist nicht rrggbb\n", argv[0], argv[2]);
		return 1;
	}
	int fd = open(argv[1], O_RDWR);
	if (fd < 0 || ioctl(fd, FBIOGET_VSCREENINFO, &var) || ioctl(fd, FBIOGET_FSCREENINFO, &fix))
		return 2;
	unsigned bytes = var.bits_per_pixel / 8;
	if (fix.type != FB_TYPE_PACKED_PIXELS || fix.visual != FB_VISUAL_TRUECOLOR || bytes < 2 || bytes > 4)
		return 2;
	uint8_t *fb = mmap(NULL, fix.smem_len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (fb == MAP_FAILED)
		return 2;
	uint32_t pixel = channel((rgb >> 16) & 0xff, &var.red) | channel((rgb >> 8) & 0xff, &var.green) |
			 channel(rgb & 0xff, &var.blue);
	/* Lage wie im Stub: (Auflösung - Bildgröße) / 2, kleinere Bilder mittig */
	unsigned x0 = w < var.xres ? (var.xres - w) / 2 : 0, x1 = w < var.xres ? x0 + w : var.xres;
	unsigned y0 = h < var.yres ? (var.yres - h) / 2 : 0, y1 = h < var.yres ? y0 + h : var.yres;
	for (unsigned y = 0; y < var.yres; y++) {
		uint8_t *row = fb + (size_t)(y + var.yoffset) * fix.line_length + (size_t)var.xoffset * bytes;
		if ((size_t)(row - fb) + (size_t)var.xres * bytes > fix.smem_len)
			break;
		for (unsigned x = 0; x < var.xres; x++) {
			if (y >= y0 && y < y1 && x >= x0 && x < x1)
				continue;
			memcpy(row + (size_t)x * bytes, &pixel, bytes);
		}
	}
	munmap(fb, fix.smem_len);
	close(fd);
	return 0;
}
