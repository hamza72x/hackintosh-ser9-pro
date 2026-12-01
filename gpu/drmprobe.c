/* drmprobe: what libdrm's device enumeration sees (the step RADV uses to find GPUs) */
#include <stdio.h>
#include <xf86drm.h>
int main(void) {
    drmDevicePtr d[8];
    int n = drmGetDevices2(0, d, 8);
    printf("drmGetDevices2: %d\n", n);
    for (int i = 0; i < n; i++) {
        printf(" dev %d bus %d nodes 0x%x", i, d[i]->bustype, d[i]->available_nodes);
        for (int t = 0; t < DRM_NODE_MAX; t++) if (d[i]->available_nodes & (1 << t)) printf(" [%s]", d[i]->nodes[t]);
        if (d[i]->bustype == DRM_BUS_PCI) printf(" pci %04x:%04x rev %02x", d[i]->deviceinfo.pci->vendor_id, d[i]->deviceinfo.pci->device_id, d[i]->deviceinfo.pci->revision_id);
        printf("\n");
    }
    if (n > 0) drmFreeDevices(d, n);
    return n > 0 ? 0 : 1;
}
