#include <abstractfile.h>
#include <xpwn/8900.h>
#include <xpwn/img2.h>
#include <xpwn/img3.h>
#include <xpwn/ibootim.h>
#include <xpwn/lzssfile.h>

AbstractFile *createAbstractFileFrom8900(AbstractFile *file) { return NULL; }
AbstractFile *createAbstractFileFromImg2(AbstractFile *file) { return NULL; }
AbstractFile *createAbstractFileFromIBootIM(AbstractFile *file) { return NULL; }
AbstractFile *createAbstractFileFromComp(AbstractFile *file) { return NULL; }
AbstractFile *duplicate8900File(AbstractFile *file, AbstractFile *backing) { return NULL; }
AbstractFile *duplicateImg2File(AbstractFile *file, AbstractFile *backing) { return NULL; }
AbstractFile *duplicateImg3File(AbstractFile *file, AbstractFile *backing) { return NULL; }
AbstractFile *duplicateCompFile(AbstractFile *file, AbstractFile *backing) { return NULL; }
AbstractFile *duplicateIBootIMFile(AbstractFile *file, AbstractFile *backing) { return NULL; }
void replaceCertificate8900(AbstractFile *file, AbstractFile *certificate) {}
void replaceCertificateImg3(AbstractFile *file, AbstractFile *certificate) {}
