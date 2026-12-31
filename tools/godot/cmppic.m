// cmppic OUT.png A.png B.png [A B ...]: rows of two pictures and their difference (x4), and how much differs (brighter by: B, in red, green, blue)
#import <AppKit/AppKit.h>
static uint8_t *load(NSString *p, size_t w, size_t h) {
    NSData *d=[NSData dataWithContentsOfFile:p]; if(!d) return NULL; CGImageRef i=[NSBitmapImageRep imageRepWithData:d].CGImage; uint8_t *b=calloc(w*h,4); CGColorSpaceRef s=CGColorSpaceCreateDeviceRGB();
    CGContextRef c=CGBitmapContextCreate(b,w,h,8,w*4,s,kCGImageAlphaNoneSkipLast); CGContextSetInterpolationQuality(c,kCGInterpolationHigh); CGContextDrawImage(c,CGRectMake(0,0,w,h),i); CGContextRelease(c); CGColorSpaceRelease(s); return b; }
int main(int n,char **v){ @autoreleasepool{ int rows=(n-2)/2; size_t W=640,H=360; uint8_t *t=calloc(3*W*H*rows,4); int k=0;
  for(int r=0;r<rows;r++){ NSString *pa=@(v[2+2*r]),*pb=@(v[3+2*r]); size_t w=1280,h=720; uint8_t *a=load(pa,w,h),*b=load(pb,w,h); if(!a||!b){ printf("%s: missing\n",v[2+2*r]); continue; }
    double sum=0,by[3]={0}; size_t o8=0,o64=0; for(size_t i=0;i<w*h;i++){ int m=0; for(int c=0;c<3;c++){ int d=abs(a[i*4+c]-b[i*4+c]); by[c]+=b[i*4+c]-a[i*4+c]; if(d>m)m=d; } sum+=m; o8+=m>8; o64+=m>64; }
    printf("%-42s mean %6.2f  over 8: %6.2f %%  over 64: %6.2f %%  brighter by %5.2f %5.2f %5.2f\n",pa.lastPathComponent.UTF8String,sum/(w*h),100.0*o8/(w*h),100.0*o64/(w*h),by[0]/(w*h),by[1]/(w*h),by[2]/(w*h));
    for(size_t y=0;y<H;y++) for(size_t x=0;x<W;x++){ uint8_t *A=a+((y*2)*w+x*2)*4,*B=b+((y*2)*w+x*2)*4,*T=t+((k*H+y)*3*W+x)*4; for(int c=0;c<3;c++){ T[c]=A[c]; T[W*4+c]=B[c]; int d=abs(A[c]-B[c])*4; T[2*W*4+c]=d>255?255:d; } T[3]=T[W*4+3]=T[2*W*4+3]=255; }
    k++; free(a); free(b); }
  CGColorSpaceRef s=CGColorSpaceCreateDeviceRGB(); CGContextRef c=CGBitmapContextCreate(t,3*W,H*k,8,3*W*4,s,kCGImageAlphaNoneSkipLast); CGImageRef i=CGBitmapContextCreateImage(c);
  [[[[NSBitmapImageRep alloc] initWithCGImage:i] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(v[1]) atomically:YES]; } }
