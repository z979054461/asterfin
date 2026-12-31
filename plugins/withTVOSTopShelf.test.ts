import withTVOSTopShelf from "./withTVOSTopShelf";

jest.mock(
  "expo/config-plugins",
  () => ({
    withInfoPlist: (config: any) => config,
    withEntitlementsPlist: (config: any) => config,
    withXcodeProject: (config: any, action: any) => action(config),
  }),
  { virtual: true },
);

const previousTV = process.env.EXPO_TV;
afterEach(() => {
  if (previousTV === undefined) delete process.env.EXPO_TV;
  else process.env.EXPO_TV = previousTV;
});

function fixture(buildNumber?: string, existingName?: string) {
  const settings: { buildSettings: Record<string, string> }[] = [
    { buildSettings: { CUSTOM_SETTING: "keep" } },
    { buildSettings: { IPHONEOS_DEPLOYMENT_TARGET: "17.0" } },
  ];
  const project = {
    pbxTargetByName: jest.fn((name: string) =>
      name === existingName ? { buildConfigurationList: "list" } : null,
    ),
    addTarget: jest.fn(() => ({
      uuid: "target",
      pbxNativeTarget: { buildConfigurationList: "list" },
    })),
    addBuildPhase: jest.fn(),
    hash: {
      project: {
        objects: {
          XCConfigurationList: {
            list: {
              buildConfigurations: [{ value: "debug" }, { value: "release" }],
            },
          },
        },
      },
    },
    pbxXCBuildConfigurationSection: () => ({
      debug: settings[0],
      release: settings[1],
    }),
  };
  const config = {
    name: "Fixture",
    slug: "fixture",
    version: "0.56.0",
    ios: {
      bundleIdentifier: "example.fixture",
      ...(buildNumber === undefined ? {} : { buildNumber }),
    },
    modResults: project,
  };
  return { config, project, settings };
}

test.each(["38", "105", "2.4.6"])(
  "new TV extension inherits build %s in every configuration",
  (build) => {
    process.env.EXPO_TV = "1";
    const { config, settings } = fixture(build);
    withTVOSTopShelf(config);
    for (const entry of settings)
      expect(entry.buildSettings).toMatchObject({
        CURRENT_PROJECT_VERSION: build,
        MARKETING_VERSION: "0.56.0",
        PRODUCT_BUNDLE_IDENTIFIER: "example.fixture.tvtopshelf",
      });
    expect(settings[0].buildSettings).toHaveProperty("CUSTOM_SETTING", "keep");
    expect(settings[1].buildSettings).toHaveProperty(
      "IPHONEOS_DEPLOYMENT_TARGET",
      "17.0",
    );
    expect(config.ios.bundleIdentifier).toBe("example.fixture");
  },
);

test.each([undefined, ""])(
  "missing/empty build keeps existing fallback",
  (build) => {
    process.env.EXPO_TV = "1";
    const { config, settings } = fixture(build);
    withTVOSTopShelf(config);
    for (const entry of settings)
      expect(entry.buildSettings).toHaveProperty(
        "CURRENT_PROJECT_VERSION",
        "1",
      );
  },
);

test("phone flavor does not create a TV target", () => {
  process.env.EXPO_TV = "0";
  const { config, project } = fixture("38");
  expect(withTVOSTopShelf(config)).toBe(config);
  expect(project.addTarget).not.toHaveBeenCalled();
});

test.each(["StreamyfinTopShelf", '"StreamyfinTopShelf"'])(
  "repeated prebuild syncs existing target %s without duplication",
  (existingName) => {
    process.env.EXPO_TV = "1";
    const { config, project, settings } = fixture("38", existingName);
    settings[0].buildSettings = {
      ...settings[0].buildSettings,
      CURRENT_PROJECT_VERSION: "3",
      MARKETING_VERSION: "0.1.0",
    };
    withTVOSTopShelf(config);
    config.ios.buildNumber = "39";
    config.version = "0.56.1";
    withTVOSTopShelf(config);

    expect(project.addTarget).not.toHaveBeenCalled();
    expect(project.addBuildPhase).not.toHaveBeenCalled();
    for (const entry of settings)
      expect(entry.buildSettings).toMatchObject({
        CURRENT_PROJECT_VERSION: "39",
        MARKETING_VERSION: "0.56.1",
      });
    expect(settings[0].buildSettings).toHaveProperty("CUSTOM_SETTING", "keep");
    expect(settings[1].buildSettings).toHaveProperty(
      "IPHONEOS_DEPLOYMENT_TARGET",
      "17.0",
    );
  },
);
