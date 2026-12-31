# Chiffon

โปรแกรมดูรูปสำหรับ Mac ที่เปิดเร็ว เลื่อนดูทั้งโฟลเดอร์ด้วยปุ่มลูกศร และแก้รูปเบื้องต้นได้ในแอปเดียว

![หน้าต่าง Chiffon](docs/img/app-viewer.png)

หน้าเว็บ: https://usachan012.github.io/chiffon/

## ดาวน์โหลด

[Chiffon 1.0 (zip)](docs/download/Chiffon-1.0.zip) ใช้กับ macOS 14 ขึ้นไป บน Mac ชิป Apple

แอปรุ่นนี้ยังไม่ได้ผ่านการ notarize จาก Apple ครั้งแรก macOS จะไม่ยอมเปิด ให้ไปที่ System Settings → Privacy & Security แล้วกด Open Anyway

SHA-256: `c281cced94c78fef3bbf3f2238834c19a3f88a8aa0b216ecd64e9c46a9d39d98`

## ทำอะไรได้

- ดูรูปทั้งโฟลเดอร์ ภาพย่อ สไลด์โชว์ PDF และ TIFF หลายหน้า
- หมุน พลิก และครอป JPG โดยไม่บีบอัดใหม่
- แปลงไฟล์ ย่อขนาด และเปลี่ยนชื่อทีละหลายรูป
- ปรับสี ใส่เอฟเฟกต์ ใส่ข้อความ เพิ่มขอบ และจับภาพหน้าจอ
- ทำงานใน App Sandbox และไม่ได้ขอสิทธิ์ใช้อินเทอร์เน็ต

## สร้างจากซอร์ส

ใช้ Xcode Command Line Tools อย่างเดียว ไม่ต้องมี Xcode

```bash
./build.sh          # สร้าง build/Chiffon.app
./test.sh           # ชุดทดสอบปกติ
./test-sandbox.sh   # ทดสอบสิทธิ์ไฟล์ใน sandbox จริง (รัน build.sh ก่อน)
```

หน้าเว็บอยู่ใน `docs/`

## In English

Chiffon is a fast, native image viewer for Apple silicon Macs (macOS 14+), with lossless JPEG rotation and cropping, batch conversion and renaming. The interface is in Thai. This build is not notarized yet, so macOS asks you to allow it in System Settings → Privacy & Security the first time.
