// What smooth surfaces send back.

/// Everything mirrors more when seen from the side (Schlick): 0 from straight ahead, 1 along the surface.
float grazing(float3 normal, float3 to_eye) {
    return pow(1 - saturate(dot(normal, to_eye)), 5);
}

/// Shiny reflection of one light, the way most engines do it (GGX). `straight` is what is mirrored from straight ahead.
float3 shine(float3 normal, float3 to_eye, float3 to_light, float rough, float3 straight) {
    float3 halfway = normalize(to_eye + to_light);
    float alpha = rough * rough;
    float normal_halfway = saturate(dot(normal, halfway));
    float normal_light = saturate(dot(normal, to_light));
    float normal_eye = max(dot(normal, to_eye), 1e-3);

    float spread = normal_halfway * normal_halfway * (alpha * alpha - 1) + 1;
    float shadowing = alpha * 0.5;
    float3 mirror_share = straight + (1 - straight) * grazing(halfway, to_eye);
    return mirror_share * (alpha * alpha / (3.14159 * spread * spread)) * 0.25
        / ((normal_light * (1 - shadowing) + shadowing) * (normal_eye * (1 - shadowing) + shadowing));
}
