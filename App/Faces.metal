#include <metal_stdlib>
using namespace metal;

// The moving pictures inside the dial, drawn by the graphics chip for every point of the face, 30 times a second.
// MovingFace in Faces.swift fills in the numbers below and says which picture.

struct Uniforms {
    float2 size;        // of the face in pixels
    float time;         // seconds since the face appeared
    float travel;       // grows with the distance ridden: what should move with the speed reads this
    float speed;        // km/h
    float push;         // -1...1, the sideways shove in a corner
    int picture;        // 0 liquid, 1 star tunnel, 2 northern lights, 3 planet, 4 black hole, 5 neon road
};

struct Scene {
    float t, tr, v, g;  // time, travel, speed, push

    // Numbers that look like chance but are always the same for the same place, and soft clouds built from them.
    float h1(float n){return fract(sin(n*127.1)*43758.5453);} float h2(float2 p){return fract(sin(dot(p,float2(127.1,311.7)))*43758.5453);}
    float no(float2 p){float2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(h2(i),h2(i+float2(1,0)),f.x),mix(h2(i+float2(0,1)),h2(i+float2(1,1)),f.x),f.y);}
    float fb(float2 p){float a=.5,s=0.;for(int i=0;i<5;i++){s+=a*no(p);p=float2x2(float2(1.6,1.2),float2(-1.2,1.6))*p;a*=.5;}return s;}
    float stars(float2 p,float k){float2 i=floor(p*k),f=fract(p*k)-.5;float r=h2(i);float2 o=float2(h2(i+3.1),h2(i+7.7))-.5;return step(.82,r)*smoothstep(.16*(r-.6)*2.,0.,length(f-o*.7))*(.5+.5*sin(t*1.5+r*60.));}
    float cl(float x){return clamp(x,0.,1.);}

    // 1 Liquid: water that rises with the speed and leans in corners, with bubbles
    float3 liquid(float2 p){float lv=mix(-.8,.42,v/55.);float s1=lv+g*.42*p.x+.035*sin(p.x*5.+t*3.1)+.018*sin(p.x*11.-t*4.3);float s2=lv+.05+g*.3*p.x+.04*sin(p.x*4.-t*2.3+1.);
        float3 c=mix(float3(.012,.02,.06),float3(.03,.06,.16),1.-length(p));float d2=s2-p.y,d1=s1-p.y;
        c=mix(c,mix(float3(.03,.3,.62),float3(.02,.08,.3),cl(d2)),smoothstep(0.,.012,d2)*.75);
        float3 w=mix(float3(.1,.68,1.),float3(.02,.1,.5),smoothstep(0.,1.1,d1));w+=float3(.15,.5,.8)*pow(fb(p*3.5+float2(t*.25,-t*.35)),3.)*1.6;
        for(int i=0;i<16;i++){float f=float(i);float2 b=float2((h1(f)-.5)*1.5+.03*sin(t*2.+f),-1.+fract(h1(f+9.)+t*(.1+.14*h1(f+5.)))*(s1+1.));float r=.012+.022*h1(f+2.);float q=length(p-b);w+=float3(.5,.85,1.)*(smoothstep(r,r*.75,q)*.22+smoothstep(r*.45,0.,length(p-b-float2(-r,r)*.35))*.6);}
        c=mix(c,w,smoothstep(0.,.012,d1));c+=float3(.55,.9,1.)*exp(-abs(d1)*55.)*.9+float3(.1,.45,.9)*exp(-abs(d1)*9.)*.28;
        float e=length(p);c+=float3(.25,.55,1.)*pow(e,7.)*.35;c+=float3(1.)*smoothstep(.34,0.,length((p-float2(-.42,.62))*float2(1.,2.1)))*.16;return c;}
    float clq(float x){return clamp(x,0.,1.);}

    // 2 Star tunnel: streaks of light rushing past
    float3 tunnel(float2 p){p.x-=g*.18*(1.-length(p));float r=length(p)+.0001,a=atan2(p.y,p.x)/6.28318+.5;float z=.55/r;float3 c=float3(.01,.012,.05);
        for(int k=0;k<3;k++){float n=36.+float(k)*26.;float id=floor(a*n),f=abs(fract(a*n)-.5)*2.;float s=h1(id+float(k)*77.);float q=fract(z*.32+tr*(.5+.35*s)+s*9.);float ln=pow(q,5.+6.*(1.-v/55.));
        c+=mix(float3(.12,.45,1.),float3(.75,.3,1.),h1(id+float(k)*13.))*ln*smoothstep(1.,.15,f)*smoothstep(.12,.6,r)*(.55+.9*v/55.);}
        float rg=abs(fract(z*.5+tr*.55)-.5);c+=float3(.15,.4,1.)*smoothstep(.07,0.,rg)*smoothstep(.25,.9,r)*.55;c+=float3(.3,.45,1.)*exp(-r*5.5)*.5;return c;}

    // 3 Northern lights over two rows of hills
    float3 aurora(float2 p){float3 c=mix(float3(.02,.05,.13),float3(.008,.012,.045),clq(p.y*.5+.5));c+=float3(.8,.9,1.)*(stars(p+.3,13.)+stars(p*1.3+2.,21.)*.6)*smoothstep(-.3,.2,p.y);
        for(int i=0;i<4;i++){float f=float(i);float x=p.x*(1.1+f*.25)+f*3.7;float b=-.12+f*.15+.2*(fb(float2(x*1.2+tr*.7,t*.07+f))-.5)*2.;float y=p.y-b;float rays=.35+.65*pow(fb(float2(x*9.+tr*1.5,t*.3+f*4.)),1.3)*1.7;float q=smoothstep(-.03,.035,y)*exp(-max(y,0.)*(3.4-f*.35));
        c+=mix(float3(.1,1.,.55),mix(float3(.15,.55,1.),float3(.75,.2,1.),clq(y*2.2)),clq(y*2.6+.1*f))*q*rays*(.34+.36*v/55.);}
        float m1=-.5+.2*fb(float2(p.x*2.2+tr*.12,1.));float m2=-.68+.25*fb(float2(p.x*3.+tr*.3,5.));c=mix(c,float3(.03,.085,.12)+float3(.02,.1,.08)*clq((p.y+.6)*2.),smoothstep(.008,-.008,p.y-m1));c=mix(c,float3(.006,.014,.026),smoothstep(.008,-.008,p.y-m2));return c;}

    // 4 Planet: low over a turning globe with clouds and city lights
    float3 planet(float2 p){float2 q=p-float2(g*.05,-1.42);float d=length(q),r=1.18;float3 c=float3(.006,.01,.035)+float3(.05,.04,.14)*pow(fb(p*1.8+4.),2.)*1.6;c+=float3(.85,.92,1.)*(stars(p+1.,12.)+.7*stars(p*1.2+5.,19.)+.4*stars(p+9.,30.));
        float at=d-r;c+=float3(.18,.5,1.)*exp(-max(at,0.)*9.)*.85+float3(.5,.8,1.)*exp(-max(at,0.)*45.)*.7;
        if(at<0.){float2 n=q/r;float z=sqrt(max(0.,1.-dot(n,n)));float lo=atan2(n.x,z)+tr*.35,la=asin(clamp(n.y,-1.,1.));float2 s=float2(lo*2.2,la*3.);float ld=smoothstep(.47,.56,fb(s*1.5));float cloud=smoothstep(.48,.78,fb(s*2.3+float2(t*.02,7.)));
        float3 o=mix(float3(.015,.07,.24),float3(.03,.11,.13),ld);float li=clq(.15+1.1*pow(1.-z,1.4)+.2*n.x);o*=.5+2.2*li;o=mix(o,float3(.55,.72,1.)*(.25+li),cloud*.62);float ct=step(.9,h2(floor(s*34.)))*ld*(1.-cloud);o+=float3(1.,.78,.42)*ct*.8*(1.-li*.7);o+=float3(.25,.6,1.)*pow(1.-z,3.2)*1.5;c=o;}
        c+=float3(.6,.85,1.)*exp(-length((p-float2(.52,-.335))*float2(1.,2.4))*9.)*.9;return c;}

    // 5 Black hole: a glowing disc turning round the dark middle, where the number stands
    float swirl(float a,float r,float sp){float w=a+1.6/r-sp/(r*1.6);return fb(float2(cos(w),sin(w))*2.6+float2(r*7.,0.))*.65+fb(float2(cos(w*2.+1.),sin(w*2.+1.))*3.+r*11.)*.45;}
    float3 hole(float2 p){float r=length(p)+.0001,a=atan2(p.y,p.x);float3 c=float3(.006,.008,.025)+float3(.8,.88,1.)*(stars(p+4.,13.)+.5*stars(p+8.,23.))*smoothstep(.6,1.,r);
        float turn=tr*.5,k=tr*.3,s1=fract(k),s2=fract(k+.5);float n=mix(swirl(a-turn,r,s1*8.),swirl(a-turn,r,s2*8.),abs(1.-2.*s1));float b=smoothstep(.5,.6,r)*smoothstep(1.02,.66,r);float dp=1.+.55*cos(a-2.6);
        float3 k3=mix(float3(.85,.95,1.),mix(float3(.15,.45,1.),float3(.45,.12,.95),clq((r-.72)*4.)),clq((r-.54)*5.));c+=k3*b*pow(n,2.)*3.1*dp*(.65+.6*v/55.);c+=float3(.75,.9,1.)*exp(-abs(r-.545)*75.)*1.1*dp;c+=float3(.15,.4,1.)*exp(-abs(r-.545)*11.)*.35;c*=smoothstep(.5,.55,r);return c+float3(.004,.006,.02);}

    // 6 Neon road at sunset, bending in corners
    float3 road(float2 p){float hz=-.2;float3 c=mix(float3(.38,.05,.42),float3(.03,.015,.12),clq((p.y-hz)*1.25));c+=float3(1.)*stars(p+2.,15.)*smoothstep(.15,.6,p.y)*.8;
        float2 s=p-float2(0.,.16);float sd=length(s);float bars=smoothstep(.0,.02,abs(fract((p.y-.5)*9.)-.5)-clq(.28-(p.y-hz)*.55));float sun=smoothstep(.47,.455,sd)*mix(1.,bars,step(p.y,.2));c=mix(c,mix(float3(.72,.06,.5),float3(.5,.2,.85),clq((p.y+.3)*1.1))*.85,sun);c+=float3(.8,.1,.6)*exp(-max(sd-.46,0.)*6.)*.28;
        float mt=hz+.02+.26*fb(float2(p.x*2.4+3.,2.))*smoothstep(.15,.8,abs(p.x));if(p.y<mt){c=float3(.05,.015,.13);c+=float3(.2,.8,1.)*smoothstep(.014,0.,abs(p.y-mt))*.9;}
        if(p.y<hz){float z=.2/(hz-p.y);float bend=g*.5*z*z*.12;float x=(p.x-bend)*z;c=float3(.025,.008,.08);float gz=abs(fract(z*1.5+tr*2.2)-.5),gx=abs(fract(x*2.2+.5)-.5);float fade=exp(-z*.16);c+=float3(.9,.12,.75)*(smoothstep(.5-.035*(1.+z*.25),.5,gz)+smoothstep(.5-.03*(1.+z*.4),.5,gx))*fade*.75;
        if(abs(x)<.56){c=float3(.018,.01,.045);}c+=float3(.2,.85,1.)*smoothstep(.05,0.,abs(abs(x)-.58))*fade*1.5;c+=float3(.2,.6,1.)*exp(-abs(abs(x)-.58)*8.)*fade*.3;c+=float3(1.)*smoothstep(.022,0.,abs(x))*step(.5,fract(z*.75+tr*1.1))*fade*.9;}
        c+=float3(.9,.3,.8)*exp(-abs(p.y-hz)*26.)*.5;return c;}
};

struct Corner { float4 position [[position]]; };

// One triangle big enough to cover the whole face.
vertex Corner faceVertex(uint id [[vertex_id]]) {
    Corner corner;
    corner.position = float4(id == 1 ? 3.0 : -1.0, id == 2 ? 3.0 : -1.0, 0.0, 1.0);
    return corner;
}

fragment float4 faceFragment(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
    float2 p = float2(in.position.x / u.size.x * 2.0 - 1.0, 1.0 - in.position.y / u.size.y * 2.0);      // -1...1, up is up
    Scene s; s.t = u.time; s.tr = u.travel; s.v = u.speed; s.g = u.push;
    float3 c = u.picture == 0 ? s.liquid(p) : u.picture == 1 ? s.tunnel(p) : u.picture == 2 ? s.aurora(p) : u.picture == 3 ? s.planet(p) : u.picture == 4 ? s.hole(p) : s.road(p);
    c = 1.0 - exp(-c * 1.5);                                // bright parts roll off softly, nothing burns out
    c *= 1.0 - 0.45 * smoothstep(0.72, 1.0, length(p));     // darker towards the edge
    return float4(c, 1.0);
}
