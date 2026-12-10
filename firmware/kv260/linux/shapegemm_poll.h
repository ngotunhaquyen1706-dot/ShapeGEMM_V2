#ifndef SHAPEGEMM_POLL_H
#define SHAPEGEMM_POLL_H

#include <linux/ioctl.h>
#include <linux/types.h>

struct sg_poll_request {
    __aligned_u64 data;
    __u32 length;
    __u32 timeout_ms;
    __u32 offset;
    __u32 value;
};

#define SG_REG_READ  _IOWR('S', 0, struct sg_poll_request)
#define SG_REG_WRITE _IOW('S', 1, struct sg_poll_request)
#define SG_TX        _IOW('S', 2, struct sg_poll_request)
#define SG_RX_ARM    _IOW('S', 3, struct sg_poll_request)
#define SG_RX_FINISH _IOWR('S', 4, struct sg_poll_request)
#define SG_RECOVER   _IO('S', 5)

#endif

