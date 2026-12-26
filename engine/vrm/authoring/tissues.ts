/** What a body itself is made of. Every other material in the file of a person is clothes. */
export const tissues = ["skin", "gums", "teeth", "eye", "tears", "lids", "hair"] as const;

export type Tissue = (typeof tissues)[number];
