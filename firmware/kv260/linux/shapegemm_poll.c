/* SPDX-License-Identifier: GPL-2.0 */
#include <linux/delay.h>
#include <linux/dma-mapping.h>
#include <linux/fs.h>
#include <linux/iopoll.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/sizes.h>
#include <linux/uaccess.h>

#include "shapegemm_poll.h"

#define DMA_BASE 0xa0000000
#define DMA_SIZE SZ_64K
#define ACC_BASE 0xa0010000
#define ACC_SIZE SZ_4K
#define BUFFER_SIZE (9 * SZ_1M)
#define DMA_MAX_LENGTH GENMASK(25, 0)

#define MM2S 0x00
#define S2MM 0x30
#define CR 0x00
#define SR 0x04
#define ADDR 0x18
#define LENGTH 0x28
#define RUN BIT(0)
#define RESET BIT(2)
#define HALTED BIT(0)
#define IDLE BIT(1)
#define IOC BIT(12)
#define ERRORS (GENMASK(6, 4) | BIT(14))
#define W1C GENMASK(14, 12)
#define ACC_STATUS 0x04
#define ACC_VERSION 0x18
#define ACC_COEFF_STATUS 0x20
#define ACC_SOFT_RESET BIT(4)

struct sg_buffer {
    void *cpu;
    dma_addr_t bus;
};

struct sg_device {
    struct device *dev;
    void __iomem *dma;
    void __iomem *acc;
    struct miscdevice misc;
    struct mutex lock;
    struct sg_buffer tx;
    struct sg_buffer rx;
    u32 rx_size;
    bool opened;
    bool poisoned;
    bool table_committed;
};

static int sg_dma_reset(struct sg_device *sg)
{
    u32 value;

    writel(RESET, sg->dma + MM2S + CR);
    return readl_poll_timeout(sg->dma + MM2S + CR, value,
                              !(value & RESET), 10, 100000);
}

static int sg_recover(struct sg_device *sg)
{
    u32 value;
    int ret;

    sg->poisoned = true;
    sg->table_committed = false;
    writel(ACC_SOFT_RESET, sg->acc);
    ret = sg_dma_reset(sg);
    if (ret)
        return ret;

    /*
     * One output record can survive SOFT_RESET. Give it a sink, then
     * reset S2MM again since an interrupted frame may never send TLAST.
     */
    writel(RUN, sg->dma + S2MM + CR);
    writel(lower_32_bits(sg->rx.bus), sg->dma + S2MM + ADDR);
    writel(BUFFER_SIZE, sg->dma + S2MM + LENGTH);
    ret = readl_poll_timeout(sg->acc + ACC_STATUS, value,
                              !(value & BIT(0)), 10, 100000);
    if (sg_dma_reset(sg) || ret)
        return -ETIMEDOUT;

    writel(W1C, sg->dma + MM2S + SR);
    writel(W1C, sg->dma + S2MM + SR);
    writel(RUN, sg->dma + MM2S + CR);
    writel(RUN, sg->dma + S2MM + CR);
    sg->rx_size = 0;
    sg->poisoned = false;
    return 0;
}

static int sg_open(struct inode *inode, struct file *file)
{
    struct sg_device *sg = container_of(file->private_data, struct sg_device, misc);
    int ret = 0;

    mutex_lock(&sg->lock);
    if (sg->opened)
        ret = -EBUSY;
    else if (sg->poisoned)
        ret = -EIO;
    else {
        ret = sg_recover(sg);
        if (!ret) {
            sg->opened = true;
            file->private_data = sg;
        }
    }
    mutex_unlock(&sg->lock);
    return ret;
}

static int sg_release(struct inode *inode, struct file *file)
{
    struct sg_device *sg = file->private_data;

    mutex_lock(&sg->lock);
    if (!sg->poisoned && sg_recover(sg))
        dev_err(sg->dev, "close recovery failed; DMA buffers quarantined\n");
    sg->opened = false;
    mutex_unlock(&sg->lock);
    return 0;
}

static int sg_start(struct sg_device *sg, unsigned int channel,
                    struct sg_buffer *buffer, u32 size)
{
    u32 status = readl(sg->dma + channel + SR);

    if (status & (HALTED | ERRORS))
        return -EIO;
    writel(W1C, sg->dma + channel + SR);
    writel(lower_32_bits(buffer->bus), sg->dma + channel + ADDR);
    dma_wmb();
    writel(size, sg->dma + channel + LENGTH);
    return 0;
}

static int sg_wait(struct sg_device *sg, unsigned int channel, u32 timeout_ms)
{
    ktime_t deadline = ktime_add_ms(ktime_get(), timeout_ms);

    do {
        u32 tx = readl(sg->dma + MM2S + SR);
        u32 rx = readl(sg->dma + S2MM + SR);
        u32 acc = readl(sg->acc + ACC_STATUS);
        u32 coeff = readl(sg->acc + ACC_COEFF_STATUS);
        u32 status = channel == MM2S ? tx : rx;

        if (((tx | rx) & ERRORS) || (status & HALTED) ||
            (acc & BIT(2)) || (coeff & BIT(2))) {
            dev_err(sg->dev, "DMA failure tx=%#x rx=%#x acc=%#x coeff=%#x\n",
                    tx, rx, acc, coeff);
            return -EIO;
        }
        /* IOC is a polled completion flag. CR interrupt enables stay zero. */
        if ((status & (IOC | IDLE)) == (IOC | IDLE)) {
            dma_rmb();
            writel(W1C, sg->dma + channel + SR);
            return 0;
        }
        usleep_range(20, 50);
    } while (ktime_before(ktime_get(), deadline));

    dev_err(sg->dev, "DMA timeout channel=%#x tx=%#x rx=%#x acc=%#x\n",
            channel, readl(sg->dma + MM2S + SR), readl(sg->dma + S2MM + SR),
            readl(sg->acc + ACC_STATUS));
    return -ETIMEDOUT;
}

static long sg_ioctl_locked(struct sg_device *sg, unsigned int cmd, unsigned long arg)
{
    struct sg_poll_request request;
    void __user *user = (void __user *)arg;
    void __user *data;
    int ret;

    if (sg->poisoned)
        return -EIO;
    if (cmd == SG_RECOVER)
        return sg_recover(sg);
    if (copy_from_user(&request, user, sizeof(request)))
        return -EFAULT;
    data = u64_to_user_ptr(request.data);

    switch (cmd) {
    case SG_REG_READ:
        if ((request.offset & 3) || request.offset < 4 ||
            request.offset > ACC_COEFF_STATUS || request.offset == 0x1c)
            return -EINVAL;
        request.value = readl(sg->acc + request.offset);
        return copy_to_user(user, &request, sizeof(request)) ? -EFAULT : 0;
    case SG_REG_WRITE:
        /* Recovery owns reset/abort. These can interrupt a DMA frame. */
        if (request.offset == 0) {
            if (request.value != 1 && request.value != 2 &&
                request.value != 4 && request.value != 32)
                return -EINVAL;
            if (request.value == 1 && !sg->table_committed)
                return -EACCES;
            if ((request.value == 2 || request.value == 4) && !sg->rx_size)
                return -EINVAL;
        } else if (request.offset == 0x1c) {
            if (request.value != 1 && request.value != 2)
                return -EINVAL;
            sg->table_committed = false;
        } else if (request.offset != 8 && request.offset != 12) {
            return -EINVAL;
        }
        writel(request.value, sg->acc + request.offset);
        if (request.offset == 0x1c && request.value == 2) {
            sg->table_committed = readl(sg->acc + ACC_COEFF_STATUS) == ((1008 << 8) | 2);
            if (!sg->table_committed)
                return -EIO;
        }
        return 0;
    case SG_TX:
    case SG_RX_ARM:
    case SG_RX_FINISH:
        break;
    default:
        return -ENOTTY;
    }

    if (!request.length || (request.length & 7) ||
        request.length > min_t(u32, BUFFER_SIZE, DMA_MAX_LENGTH) ||
        !request.timeout_ms || request.timeout_ms > 60000)
        return -EINVAL;

    if (cmd == SG_RX_ARM) {
        if (sg->rx_size)
            return -EBUSY;
        ret = sg_start(sg, S2MM, &sg->rx, request.length);
        if (!ret)
            sg->rx_size = request.length;
    } else if (cmd == SG_TX) {
        if (copy_from_user(sg->tx.cpu, data, request.length))
            return -EFAULT;
        ret = sg_start(sg, MM2S, &sg->tx, request.length);
        if (!ret)
            ret = sg_wait(sg, MM2S, request.timeout_ms);
    } else {
        if (!sg->rx_size || request.length != sg->rx_size)
            return -EINVAL;
        ret = sg_wait(sg, S2MM, request.timeout_ms);
        if (!ret) {
            request.length = readl(sg->dma + S2MM + LENGTH);
            if (!request.length || (request.length & 7) || request.length > sg->rx_size)
                ret = -EPROTO;
        }
        if (!ret) {
            sg->rx_size = 0;
            if (copy_to_user(data, sg->rx.cpu, request.length) ||
                copy_to_user(user, &request, sizeof(request)))
                ret = -EFAULT;
        }
    }

    if (ret && sg_recover(sg))
        dev_err(sg->dev, "recovery failed; DMA buffers quarantined\n");
    return ret;
}

static long sg_ioctl(struct file *file, unsigned int cmd, unsigned long arg)
{
    struct sg_device *sg = file->private_data;
    long ret;

    mutex_lock(&sg->lock);
    ret = sg_ioctl_locked(sg, cmd, arg);
    mutex_unlock(&sg->lock);
    return ret;
}

static const struct file_operations sg_fops = {
    .owner = THIS_MODULE,
    .open = sg_open,
    .release = sg_release,
    .unlocked_ioctl = sg_ioctl,
#ifdef CONFIG_COMPAT
    .compat_ioctl = compat_ptr_ioctl,
#endif
    .llseek = no_llseek,
};

static void __iomem *sg_map(struct platform_device *pdev, unsigned int index,
                            resource_size_t base, resource_size_t size)
{
    struct resource *res = platform_get_resource(pdev, IORESOURCE_MEM, index);

    if (!res || res->start != base || resource_size(res) != size)
        return ERR_PTR(-EINVAL);
    return devm_ioremap_resource(&pdev->dev, res);
}

static int sg_alloc(struct device *dev, struct sg_buffer *buffer)
{
    buffer->cpu = dmam_alloc_coherent(dev, BUFFER_SIZE, &buffer->bus, GFP_KERNEL);
    if (!buffer->cpu)
        return -ENOMEM;
    if ((buffer->bus & 7) || buffer->bus > SZ_2G - BUFFER_SIZE)
        return -ERANGE;
    return 0;
}

static int sg_probe(struct platform_device *pdev)
{
    struct device *dev = &pdev->dev;
    struct sg_device *sg;
    int ret;

    sg = devm_kzalloc(dev, sizeof(*sg), GFP_KERNEL);
    if (!sg)
        return -ENOMEM;
    sg->dev = dev;
    sg->dma = sg_map(pdev, 0, DMA_BASE, DMA_SIZE);
    if (IS_ERR(sg->dma))
        return PTR_ERR(sg->dma);
    sg->acc = sg_map(pdev, 1, ACC_BASE, ACC_SIZE);
    if (IS_ERR(sg->acc))
        return PTR_ERR(sg->acc);
    if (readl(sg->acc + ACC_VERSION) != 0x00020001)
        return -ENODEV;
    /* The register is 32-bit, but HP0 can reach only the low 2 GiB. */
    ret = dma_set_mask_and_coherent(dev, DMA_BIT_MASK(31));
    if (ret)
        return ret;
    ret = sg_alloc(dev, &sg->tx);
    if (ret)
        return ret;
    ret = sg_alloc(dev, &sg->rx);
    if (ret)
        return ret;

    mutex_init(&sg->lock);
    sg->misc.minor = MISC_DYNAMIC_MINOR;
    sg->misc.name = "shapegemm-poll";
    sg->misc.fops = &sg_fops;
    sg->misc.mode = 0600;
    sg->misc.parent = dev;
    return misc_register(&sg->misc);
}

static const struct of_device_id sg_match[] = {
    { .compatible = "shapegemm,v2-1-poll" },
    {}
};

static struct platform_driver sg_driver = {
    .probe = sg_probe,
    .driver = {
        .name = "shapegemm-poll",
        .of_match_table = sg_match,
        .suppress_bind_attrs = true,
    },
};
builtin_platform_driver(sg_driver);

