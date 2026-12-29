"""Warm cast-stone material, anatomical accents and studio lighting for Atlas."""

FRAG = """#version 330
in vec3 N;
in vec2 uv;
in vec3 position;
in vec2 tag;
in vec3 rest;
in vec4 anatomy;
in float relief;
out vec4 fragColor;
uniform mat3 camera;
uniform mat3 lamp;
uniform sampler2D skin;
uniform sampler2D uniformMap;
uniform sampler2D nBody;
uniform sampler2D nHead;
uniform sampler2D shadowMap;
uniform float effort;
uniform bool liftChest;

// Soft shadows with slope bias. Close contacts read darker than cast shadows.
vec2 shadows(vec3 point, float cosine){
    vec3 q=lamp*point;
    vec2 st=q.xy*.25+.5;
    float depth=.5-q.z*.18-.00062-.00135*(1.-abs(cosine));
    vec2 sum=vec2(0.);
    for (int i=0;i<24;i++){
        float r=sqrt((float(i)+.5)/24.);
        float a=float(i)*2.39996323;
        vec2 delta=vec2(cos(a),sin(a))*r*.0034;
        float z=depth-texture(shadowMap,st+delta).r;
        float block=smoothstep(.0001,.0013,z);
        sum+=block*vec2(1.,1.-smoothstep(.004,.028,z));
    }
    return sum/24.;
}

vec3 perturb(vec3 n,vec3 texN,float amount){
    vec3 a=dFdx(position), b=dFdy(position);
    vec2 c=dFdx(uv), d=dFdy(uv);
    vec3 T=c.x*cross(b,n)+d.x*cross(n,a);
    vec3 B=c.y*cross(b,n)+d.y*cross(n,a);
    float s=inversesqrt(max(dot(T,T),dot(B,B))+1e-14);
    return normalize(n*max(.35,texN.z)+amount*(T*texN.x+B*texN.y)*s);
}

// Each incision follows a muscle in undeformed coordinates. The frequency
// fades with screen footprint to prevent shimmers on the far side of a limb.
float striae(float across,float along){
    float q=across*985.+.79*sin(across*352.+along*20.)
        +.4*sin(across*633.-along*32.)+.74*sin(along*29.+across*52.);
    float w=fwidth(q);
    float broad=sin(q)*(1.-smoothstep(.5,3.55,w));
    float fine=sin(q*1.62+.8*sin(along*8.))*(1.-smoothstep(.37,2.,w));
    return broad+.47*fine;
}

float fibers(vec3 P){
    float x=abs(P.x),y=P.y,z=P.z;
    // Thigh bundles fan out from the patella. Calves have a smaller arc.
    float theta=atan(x-.106+.042*(z-.5),y-.019+.038*(1.-smoothstep(.33,.51,z)));
    float q=67.*theta+1.4*sin(8.*theta+26.*z)+.72*sin(30.*theta-17.*z)
         +.4*sin(77.*theta+z*28.)+.61*sin(14.*z);
    float leg=.62*sin(q)*(1.-smoothstep(.65,3.54,fwidth(q)));
    leg*=.3+.7*smoothstep(.014,.093,abs(z-.492));
    // Upper arm and forearm striations follow the two resting axes.
    float s=(x-z)*.7071;
    float v=.7071*(x+z-1.64);
    float u=atan(v,y+.024-.5*max(0.,x-.406));
    float qArm=52.*u+1.2*sin(12.*u+12.*s)+.89*sin(41.*u-31.*s)+.63*sin(62.*u+16.*s);
    float arm=.89*sin(qArm)*(1.-smoothstep(.63,3.37,fwidth(qArm)));
    // Pectorals converge towards the upper arm. Flanks are oblique.
    float pec=.71*striae((z-1.346)*(1.+3.45*x)-.24*x+.15*y-.007*cos(x*17.),x);
    float gut=.4*striae(x-.1*max(0.,z-1.105)-.22*y+.003*sin(x*22.+z*37.),z);
    float back=striae(x-.46*(z-1.24)-.19*y,z);
    float torso=mix(back,mix(gut,pec,smoothstep(1.235,1.31,z)),smoothstep(-.05,.05,y));
    float chest=mix(torso,arm,smoothstep(.16,.233,x));
    float f=mix(leg,chest,smoothstep(.77,1.05,z));
    return f*smoothstep(.13,.25,z)*(1.-smoothstep(.535,.584,x))
        *(1.-smoothstep(1.46,1.548,z));
}

void main(){
    bool gear=tag.x>1.5;
    bool head=tag.x>.5&&!gear;
    float shorts=smoothstep(.444,.556,anatomy.z);
    float waistband=shorts*smoothstep(.865,.903,rest.z);
    float shoes=smoothstep(.33,.65,anatomy.w);
    float primary=smoothstep(.12,.87,clamp(anatomy.x,0.,1.));
    float secondary=smoothstep(.22,.96,clamp(anatomy.y,0.,1.))*(1.-primary);
    float fire=clamp(effort,0.,1.);
    vec3 n=normalize(N);
    vec3 source=head?texture(skin,uv).rgb:texture(uniformMap,uv).rgb;
    float dye=dot(source,vec3(.27,.58,.15));
    vec3 normalMap=(head?texture(nHead,uv):texture(nBody,uv)).rgb*2.-1.;
    float groove=fibers(rest);
    float carve=clamp(relief*.012,-.066,.055);
    // For the anatomy there is no jersey texture. Use the source normal
    // maps on the face, hair, hand creases, shoes and athletic shorts.
    float hand=smoothstep(.542,.60,abs(rest.x));
    float mapping=head?.82:max(.44*hand,max(.55*shorts*(1.-waistband),.72*shoes));
    vec3 detail=perturb(n,normalMap,mapping);
    vec3 albedo=vec3(.884,.872,.841);
    float rough=.64;
    float sheen=.065;

    if(gear){
        bool steel=tag.x>2.5&&tag.x<3.5;
        albedo=steel?vec3(.43,.45,.465):(tag.x<2.5?vec3(.172,.184,.198):vec3(.31,.326,.33));
        sheen=steel?.55:.145;
        rough=steel?.26:.48;
    }else{
        n=detail;
        if(head){
            // Preserve subtle features without photographic eyebrows on stone.
            bool carvedHair=dot(uv,uv)<1.e-10;
            float hair=carvedHair?.45:1.-smoothstep(.152,.415,dye);
            float eyeLine=carvedHair?0.:1.-smoothstep(.01,.08,dye);
            float strands=smoothstep(.2,.7,hair)*smoothstep(1.71,1.743,rest.z);
            float line=rest.x+.15*rest.y-.008*sin(72.*rest.x+99.*rest.z);
            float locks=striae(line,rest.z+.29*rest.y)*strands;
            albedo*=1.-.075*hair-.073*eyeLine+.023*locks;
            sheen=.056+.032*strands;
        }else{
            float striation=groove*(1.-max(shoes,shorts));
            albedo*=1.+carve+.021*striation;
            vec3 graphite=vec3(.208,.215,.233)*clamp(.84+.53*dye,.86,1.24);
            // The elastic crosses two mesh islands. Keep its lighting independent
            // of the old vest seam and retain blended muscle overlays.
            float welt=smoothstep(.929,.936,rest.z)-smoothstep(.939,.942,rest.z);
            graphite=mix(graphite,vec3(.182,.192,.209)+.033*welt,waistband);
            albedo=mix(albedo,graphite,shorts);
            albedo=mix(albedo,vec3(.936,.928,.901)*(.79+.235*dye),shoes);
            // Primary muscles remain readable during recovery. The small
            // variation in saturation follows the concentric part of a rep.
            vec3 vermilion=mix(vec3(.924,.323,.245),vec3(.978,.118,.083),fire);
            vec3 blush=mix(vec3(.894,.634,.552),vec3(.923,.543,.472),fire);
            float surface=1.+carve+.039*striation;
            albedo=mix(albedo,blush*surface,secondary*.72);
            albedo=mix(albedo,vermilion*surface,primary);
            sheen=mix(.064,.034,shorts)+.039*primary;
            rough=mix(.61,.79,shorts)-.074*primary;
        }
    }

    vec3 v=camera*n;
    vec3 keyDir=transpose(lamp)*vec3(0,0,1);
    float cosine=dot(n,keyDir);
    vec2 shadow=shadows(position,cosine);
    float key=smoothstep(-.19,1.12,cosine)*(1.-.84*shadow.x);
    float fill=clamp(dot(v,normalize(vec3(.82,.12,.48))),0.,1.);
    float sky=.5+max(-.5,.5*n.z);
    float rim=max(0.,dot(v,normalize(vec3(.79,.54,-.26))));
    vec3 halfVector=normalize(camera*keyDir+vec3(0.,0.,1.));
    float spec=pow(max(0.,dot(v,halfVector)),9./(rough*rough));
    float edge=pow(1.-clamp(v.z,0.,1.),3.);
    vec3 exposure=vec3(.481,.478,.502)+vec3(.153,.159,.186)*sky
        +vec3(.498,.476,.442)*key+vec3(.169,.171,.187)*fill;
    vec3 light=albedo*exposure;
    light+=sheen*spec*(1.-shadow.x*.84);
    light+=vec3(.928,.958,1.)*(.217*pow(rim,3.3)+.052*edge);
    light*=1.-.091*shadow.y;
    // Attenuate seam-normal discontinuities only in the elastic.
    light=mix(light,albedo*.91,waistband*.72);
    // Soft shoulder roll-off keeps white surfaces readable on light UIs.
    vec3 hot=max(light-.85,vec3(0.));
    light=min(light,vec3(.85))+hot/(1.+hot*4.55);
    // Preserve the red cue on the underside of the chest in both push-ups.
    if(liftChest) light.r=max(light.r,primary*(.704+.091*fire));
    fragColor=vec4(clamp(light,0.,1.),1.);
}
"""
